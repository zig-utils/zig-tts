//! Multi-format pure-Zig audio export & resampling built on `zig-audio`:
//! - WAV (`s16le`, `f32le`) via `zig-audio.WavWriter`
//! - FLAC (RFC 9639 lossless, universally browser-decodable) via `zig-audio.FlacWriter`
//! - IMA-ADPCM WAV (4:1 compressed RFC WAV tag `0x0011`, ~96 kbps at 24 kHz mono)
//! - Raw PCM (`s16le`, `f32le`)
const std = @import("std");
const math = std.math;
const audio = @import("audio");
const tensor = @import("tensor");

pub const OutputFormat = enum {
    wav_s16,
    wav_f32,
    flac,
    wav_adpcm,
    pcm_s16,
    pcm_f32,
    aiff,

    pub fn parse(s: []const u8) !OutputFormat {
        if (std.ascii.eqlIgnoreCase(s, "wav") or std.ascii.eqlIgnoreCase(s, "wav_s16")) return .wav_s16;
        if (std.ascii.eqlIgnoreCase(s, "wav_f32")) return .wav_f32;
        if (std.ascii.eqlIgnoreCase(s, "flac")) return .flac;
        if (std.ascii.eqlIgnoreCase(s, "adpcm") or std.ascii.eqlIgnoreCase(s, "wav_adpcm")) return .wav_adpcm;
        if (std.ascii.eqlIgnoreCase(s, "pcm") or std.ascii.eqlIgnoreCase(s, "pcm_s16") or std.ascii.eqlIgnoreCase(s, "s16le")) return .pcm_s16;
        if (std.ascii.eqlIgnoreCase(s, "pcm_f32") or std.ascii.eqlIgnoreCase(s, "f32le")) return .pcm_f32;
        if (std.ascii.eqlIgnoreCase(s, "aiff") or std.ascii.eqlIgnoreCase(s, "aif")) return .aiff;
        return error.UnsupportedFormat;
    }

    pub fn extension(self: OutputFormat) []const u8 {
        return switch (self) {
            .wav_s16, .wav_f32, .wav_adpcm => "wav",
            .flac => "flac",
            .pcm_s16, .pcm_f32 => "pcm",
            .aiff => "aiff",
        };
    }

    pub fn mimeType(self: OutputFormat) []const u8 {
        return switch (self) {
            .wav_s16, .wav_f32, .wav_adpcm => "audio/wav",
            .flac => "audio/flac",
            .pcm_s16, .pcm_f32 => "application/octet-stream",
            .aiff => "audio/aiff",
        };
    }
};

pub const AudioStats = struct {
    rms_db: f32,
    peak_db: f32,
    duration_sec: f64,
    clipped_samples: usize,
    silence_ratio: f32,
};

pub const DecodedAudio = struct {
    mono_pcm: []f32,
    sample_rate: u32,
    channels: u16,

    pub fn deinit(self: *DecodedAudio, allocator: std.mem.Allocator) void {
        allocator.free(self.mono_pcm);
        self.* = undefined;
    }
};

/// Decode any WAV, FLAC, AIFF, or OGG/Vorbis audio container into downmixed mono float32 PCM.
pub fn decodeAudioBytes(allocator: std.mem.Allocator, bytes: []const u8) !DecodedAudio {
    var frame: audio.AudioFrame = if (audio.wav.isWav(bytes))
        try audio.wav.decode(allocator, bytes)
    else if (audio.flac.isFlac(bytes))
        try audio.flac.decode(allocator, bytes)
    else if (audio.aiff.isAiff(bytes))
        try audio.aiff.decode(allocator, bytes)
    else if (audio.ogg.isOgg(bytes))
        try audio.ogg.decode(allocator, bytes)
    else
        return error.UnsupportedFormat;
    defer frame.deinit();
    if (frame.num_samples == 0 or frame.channels == 0) return error.InvalidAudio;

    const mono = try allocator.alloc(f32, frame.num_samples);
    const ch_f: f32 = @floatFromInt(frame.channels);
    for (0..frame.num_samples) |i| {
        var acc: f32 = 0.0;
        for (0..frame.channels) |ch| acc += frame.getSampleF32(i, @intCast(ch));
        mono[i] = acc / ch_f;
    }
    return .{
        .mono_pcm = mono,
        .sample_rate = frame.sample_rate,
        .channels = frame.channels,
    };
}

/// Compute fast quality telemetry (RMS dBFS, peak dBFS, duration, clipped count, silence ratio)
/// on a float32 PCM buffer.
pub fn analyzePcm(pcm: []const f32, sample_rate: u32) AudioStats {
    if (pcm.len == 0 or sample_rate == 0) {
        return .{
            .rms_db = -100.0,
            .peak_db = -100.0,
            .duration_sec = 0.0,
            .clipped_samples = 0,
            .silence_ratio = 1.0,
        };
    }
    var sq: f64 = 0.0;
    var peak: f32 = 0.0;
    var clipped: usize = 0;
    var silent: usize = 0;
    for (pcm) |raw| {
        const s: f32 = if (math.isFinite(raw)) raw else 0.0;
        const a = @abs(s);
        sq += @as(f64, s) * @as(f64, s);
        if (a > peak) peak = a;
        if (a >= 0.999) clipped += 1;
        if (a < 0.002) silent += 1;
    }
    const n_f: f64 = @floatFromInt(pcm.len);
    const rms: f64 = @sqrt(sq / n_f);
    return .{
        .rms_db = if (rms > 1e-9) @floatCast(20.0 * @log10(rms)) else -100.0,
        .peak_db = if (peak > 1e-9) 20.0 * @log10(peak) else -100.0,
        .duration_sec = n_f / @as(f64, @floatFromInt(sample_rate)),
        .clipped_samples = clipped,
        .silence_ratio = @floatCast(@as(f64, @floatFromInt(silent)) / n_f),
    };
}

/// Anti-aliased Kaiser-windowed sinc resampling (`zig-tensor.spectral.resampleSinc`)
/// whenever `target_rate != 0 and target_rate != src_rate`.
pub fn resampleMonoIfNeeded(
    allocator: std.mem.Allocator,
    pcm: []const f32,
    src_rate: u32,
    target_rate: u32,
) !struct { data: []f32, rate: u32 } {
    if (src_rate == 0 or target_rate == 0 or target_rate == src_rate or pcm.len == 0) {
        return .{ .data = try allocator.dupe(f32, pcm), .rate = src_rate };
    }
    const resampled = try tensor.spectral.resampleSinc(allocator, pcm, src_rate, target_rate, 16);
    return .{ .data = resampled, .rate = target_rate };
}

inline fn sanitizeSample(s: f32) f32 {
    return if (math.isFinite(s)) math.clamp(s, -1.0, 1.0) else 0.0;
}

inline fn sampleToI16(s: f32) i16 {
    const clean = sanitizeSample(s);
    const scaled = @round(clean * 32767.0);
    return @intFromFloat(math.clamp(scaled, -32768.0, 32767.0));
}

/// Encode mono float32 PCM into the requested container/stream format.
pub fn encode(
    allocator: std.mem.Allocator,
    pcm: []const f32,
    sample_rate: u32,
    format: OutputFormat,
) ![]u8 {
    const sr: u32 = if (sample_rate == 0) 24000 else sample_rate;
    switch (format) {
        .wav_s16 => {
            var frame = try audio.AudioFrame.init(allocator, pcm.len, .s16le, 1, sr);
            defer frame.deinit();
            for (pcm, 0..) |s, i| frame.setSampleF32(i, 0, sanitizeSample(s));
            return audio.wav.encode(allocator, &frame);
        },
        .wav_f32 => {
            var frame = try audio.AudioFrame.init(allocator, pcm.len, .f32le, 1, sr);
            defer frame.deinit();
            for (pcm, 0..) |s, i| frame.setSampleF32(i, 0, sanitizeSample(s));
            return audio.wav.encode(allocator, &frame);
        },
        .flac => {
            const samples_i32 = try allocator.alloc(i32, pcm.len);
            defer allocator.free(samples_i32);
            for (pcm, 0..) |s, i| {
                samples_i32[i] = @as(i32, sampleToI16(s));
            }
            var writer = try audio.FlacWriter.init(allocator, 1, sr, 16);
            defer writer.deinit();
            try writer.writeSamples(samples_i32);
            return writer.finalize();
        },
        .wav_adpcm => return encodeImaAdpcmWav(allocator, pcm, sr),
        .pcm_s16 => {
            const out = try allocator.alloc(u8, pcm.len * 2);
            for (pcm, 0..) |s, i| {
                const v = sampleToI16(s);
                std.mem.writeInt(i16, out[i * 2 ..][0..2], v, .little);
            }
            return out;
        },
        .pcm_f32 => {
            const out = try allocator.alloc(u8, pcm.len * 4);
            for (pcm, 0..) |s, i| {
                const clean = sanitizeSample(s);
                std.mem.writeInt(u32, out[i * 4 ..][0..4], @bitCast(clean), .little);
            }
            return out;
        },
        .aiff => {
            var frame = try audio.AudioFrame.init(allocator, pcm.len, .s16le, 1, sr);
            defer frame.deinit();
            for (pcm, 0..) |s, i| frame.setSampleF32(i, 0, sanitizeSample(s));
            return audio.aiff.encode(allocator, &frame);
        },
    }
}

const ima_index_table = [16]i8{ -1, -1, -1, -1, 2, 4, 6, 8, -1, -1, -1, -1, 2, 4, 6, 8 };
const ima_step_table = [89]i32{
    7,     8,     9,     10,    11,    12,    13,    14,    16,    17,   19,   21,   23,    25,    28,    31,
    34,    37,    41,    45,    50,    55,    60,    66,    73,    80,   88,   97,   107,   118,   130,   143,
    157,   173,   190,   209,   230,   253,   279,   307,   337,   371,  408,  449,  494,   544,   598,   658,
    724,   796,   876,   963,   1060,  1166,  1282,  1411,  1552,  1707, 1878, 2066, 2272,  2499,  2749,  3024,
    3327,  3660,  4026,  4428,  4871,  5358,  5894,  6484,  7132,  7845, 8630, 9493, 10442, 11487, 12635, 13899,
    15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
};

/// RFC-compliant Mono IMA-ADPCM WAV (`WAVE_FORMAT_DVI_ADPCM = 0x0011`), 4:1 compression ratio.
fn encodeImaAdpcmWav(allocator: std.mem.Allocator, pcm: []const f32, sample_rate: u32) ![]u8 {
    const block_align: u16 = 256;
    const samples_per_block: u16 = (block_align - 4) * 2 + 1; // 505 samples per 256-byte block
    const num_blocks: usize = (pcm.len + samples_per_block - 1) / samples_per_block;
    const data_bytes: usize = num_blocks * block_align;
    const header_len: usize = 60; // RIFF(12) + fmt(28) + fact(12) + data(8)

    const out = try allocator.alloc(u8, header_len + data_bytes);
    @memset(out, 0);

    @memcpy(out[0..4], "RIFF");
    std.mem.writeInt(u32, out[4..8], @intCast(header_len + data_bytes - 8), .little);
    @memcpy(out[8..12], "WAVE");
    @memcpy(out[12..16], "fmt ");
    std.mem.writeInt(u32, out[16..20], 20, .little);
    std.mem.writeInt(u16, out[20..22], 0x0011, .little); // DVI/IMA ADPCM
    std.mem.writeInt(u16, out[22..24], 1, .little); // mono
    std.mem.writeInt(u32, out[24..28], sample_rate, .little);
    std.mem.writeInt(u32, out[28..32], (sample_rate * block_align) / samples_per_block, .little);
    std.mem.writeInt(u16, out[32..34], block_align, .little);
    std.mem.writeInt(u16, out[34..36], 4, .little); // 4 bits per sample
    std.mem.writeInt(u16, out[36..38], 2, .little); // cbSize
    std.mem.writeInt(u16, out[38..40], samples_per_block, .little);
    @memcpy(out[40..44], "fact");
    std.mem.writeInt(u32, out[44..48], 4, .little);
    std.mem.writeInt(u32, out[48..52], @intCast(pcm.len), .little);
    @memcpy(out[52..56], "data");
    std.mem.writeInt(u32, out[56..60], @intCast(data_bytes), .little);

    var step_idx: i32 = 0;
    for (0..num_blocks) |b| {
        const blk = out[header_len + b * block_align ..][0..block_align];
        const s0_idx = b * samples_per_block;
        var pred: i32 = if (s0_idx < pcm.len) @as(i32, sampleToI16(pcm[s0_idx])) else 0;
        std.mem.writeInt(i16, blk[0..2], @intCast(math.clamp(pred, -32768, 32767)), .little);
        blk[2] = @intCast(math.clamp(step_idx, 0, 88));
        blk[3] = 0;

        var out_byte: usize = 4;
        var nibble_pos: usize = 0;
        var packed_byte: u8 = 0;

        for (1..samples_per_block) |k| {
            const si = s0_idx + k;
            const target: i32 = if (si < pcm.len) @as(i32, sampleToI16(pcm[si])) else 0;
            var diff = target - pred;
            var code: u8 = 0;
            if (diff < 0) {
                code = 8;
                diff = -diff;
            }
            const step = ima_step_table[@intCast(step_idx)];
            var delta = step >> 3;
            if (diff >= step) {
                code |= 4;
                diff -= step;
                delta += step;
            }
            if (diff >= (step >> 1)) {
                code |= 2;
                diff -= step >> 1;
                delta += step >> 1;
            }
            if (diff >= (step >> 2)) {
                code |= 1;
                delta += step >> 2;
            }
            if ((code & 8) != 0) pred -= delta else pred += delta;
            pred = math.clamp(pred, -32768, 32767);
            step_idx = math.clamp(step_idx + ima_index_table[code], 0, 88);

            if (nibble_pos == 0) {
                packed_byte = code & 0x0F;
                nibble_pos = 1;
            } else {
                packed_byte |= (code & 0x0F) << 4;
                blk[out_byte] = packed_byte;
                out_byte += 1;
                nibble_pos = 0;
            }
        }
    }
    return out;
}

test "encode produces valid WAV, FLAC, IMA-ADPCM, and PCM bytes" {
    const a = std.testing.allocator;
    var pcm: [1024]f32 = undefined;
    for (0..pcm.len) |i| pcm[i] = 0.4 * @sin(2.0 * math.pi * 440.0 * @as(f32, @floatFromInt(i)) / 24000.0);

    const wav = try encode(a, &pcm, 24000, .wav_s16);
    defer a.free(wav);
    try std.testing.expect(audio.wav.isWav(wav));

    const flac = try encode(a, &pcm, 24000, .flac);
    defer a.free(flac);
    try std.testing.expectEqualStrings("fLaC", flac[0..4]);

    const adpcm = try encode(a, &pcm, 24000, .wav_adpcm);
    defer a.free(adpcm);
    try std.testing.expect(audio.wav.isWav(adpcm));
    try std.testing.expect(adpcm.len < wav.len / 2);

    const aiff = try encode(a, &pcm, 24000, .aiff);
    defer a.free(aiff);
    try std.testing.expect(audio.aiff.isAiff(aiff));

    // Non-finite samples must sanitize cleanly without panic
    const bad = [_]f32{ math.nan(f32), math.inf(f32), -math.inf(f32), 0.5 };
    const s16 = try encode(a, &bad, 24000, .pcm_s16);
    defer a.free(s16);
    try std.testing.expectEqual(@as(usize, 8), s16.len);
    try std.testing.expectEqual(@as(i16, 0), std.mem.readInt(i16, s16[0..2], .little));
    try std.testing.expectEqual(@as(i16, 16384), std.mem.readInt(i16, s16[6..8], .little));

    const st = analyzePcm(&pcm, 24000);
    try std.testing.expect(st.peak_db < -7.0 and st.peak_db > -9.0);
    try std.testing.expect(st.rms_db < st.peak_db);
    try std.testing.expectEqual(@as(usize, 0), st.clipped_samples);
    try std.testing.expect(st.silence_ratio < 0.1);
}
