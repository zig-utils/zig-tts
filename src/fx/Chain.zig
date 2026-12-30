//! Character Voice Mastering FX Rack built directly on `zig-audio`:
//! DC removal -> High-Pass + ParametricEQ -> Deesser -> Compressor -> Tape/Tube Saturation ->
//! Optional Divine Sub-Octave & Shimmer Layer -> Algorithmic Reverb -> Two-Pass EBU R128 LUFS
//! Loudness Normalization -> Brickwall Limiter -> Silence Trim/Pad.
const std = @import("std");
const math = std.math;
const audio = @import("audio");
const voice_mod = @import("../voice/Voice.zig");

pub const FxSpec = voice_mod.FxSpec;

pub const MasterReport = struct {
    integrated_lufs: f32,
    true_peak_db: f32,
    gain_applied_db: f32,
};

/// Run the full character mastering FX chain in-place on `samples` (mono float32 at `sample_rate`).
/// Returns a newly allocated trimmed/tailed slice (caller owns it) plus loudness report.
pub fn processChain(
    allocator: std.mem.Allocator,
    input: []const f32,
    sample_rate: u32,
    spec: FxSpec,
    override_reverb_wet: ?f32,
) !struct { pcm: []f32, report: MasterReport } {
    if (input.len == 0 or sample_rate == 0) {
        return .{
            .pcm = try allocator.alloc(f32, 0),
            .report = .{ .integrated_lufs = -70.0, .true_peak_db = -100.0, .gain_applied_db = 0.0 },
        };
    }

    const rev_wet = override_reverb_wet orelse spec.reverb_wet;
    const has_reverb = (spec.enabled and spec.reverb_preset != .none and rev_wet > 0.005);
    const tail_ms: usize = if (!has_reverb) 0 else switch (spec.reverb_preset) {
        .none => 0,
        .small_room => 400,
        .medium_room, .plate => 600,
        .large_hall => 850,
        .cathedral => 1100,
    };
    const tail_samples: usize = @as(usize, sample_rate) * tail_ms / 1000;

    var buf = try allocator.alloc(f32, input.len + tail_samples);
    defer allocator.free(buf);
    @memcpy(buf[0..input.len], input);
    if (tail_samples > 0) @memset(buf[input.len..], 0.0);
    // Sanitize any non-finite input samples before IIR filters so NaN/Inf cannot poison filter state
    for (buf[0..input.len]) |*s| {
        if (!math.isFinite(s.*)) s.* = 0.0;
    }

    // 1. DC Offset removal
    audio.processing.removeDcOffset(buf, 0.995);

    if (spec.enabled) {
        // 2. Subsonic High-Pass + Multi-band Parametric EQ (zig-audio.ParametricEQ)
        var eq = try audio.ParametricEQ.init(allocator, sample_rate, 1);
        defer eq.deinit();
        if (spec.high_pass_hz >= 20.0) {
            try eq.addBand(spec.high_pass_hz, 0.0, 0.707, .high_pass);
        }
        for (0..@min(spec.eq_count, spec.eq_bands.len)) |i| {
            const b = spec.eq_bands[i];
            const ft: audio.FilterType = switch (b.filter_type) {
                .low_shelf => .low_shelf,
                .high_shelf => .high_shelf,
                .peak => .peak,
                .high_pass => .high_pass,
                .low_pass => .low_pass,
            };
            try eq.addBand(b.freq_hz, b.gain_db, b.q, ft);
        }
        eq.process(buf);

        // 3. De-esser (zig-audio.Deesser)
        if (spec.deesser_enabled) {
            var ds = audio.Deesser.init(allocator, sample_rate, 1);
            ds.frequency = math.clamp(spec.deesser_freq_hz, 3500.0, 10000.0);
            ds.threshold_db = spec.deesser_threshold_db;
            ds.threshold = math.pow(f32, 10.0, ds.threshold_db / 20.0);
            ds.process(buf);
        }

        // 4. Broadcast/Dialogue Compressor (zig-audio.Compressor)
        if (spec.compressor_enabled) {
            var comp = audio.Compressor.init(@floatFromInt(sample_rate));
            comp.setThreshold(spec.compressor_threshold_db);
            comp.setRatio(spec.compressor_ratio);
            comp.setAttack(spec.compressor_attack_ms);
            comp.setRelease(spec.compressor_release_ms);
            comp.processBuffer(buf);
        }

        // 5. Analog Warmth / Grit (zig-audio.TapeSaturation / soft tube curve)
        if (spec.saturation_mode != .none and spec.saturation_drive > 0.005) {
            switch (spec.saturation_mode) {
                .tape => {
                    var tape = audio.TapeSaturation.init(sample_rate);
                    tape.setDrive(1.0 + spec.saturation_drive * 3.0);
                    tape.setSaturation(math.clamp(spec.saturation_drive, 0.0, 0.8));
                    tape.setWarmth(0.35);
                    tape.setWowFlutter(0.0, 0.0); // Zero pitch wobble on spoken dialogue
                    for (buf) |*s| s.* = tape.processSample(s.*);
                    audio.processing.removeDcOffset(buf, 0.995);
                },
                .tube => {
                    const drive = 1.0 + spec.saturation_drive * 2.5;
                    for (buf) |*s| {
                        const x = s.* * drive;
                        // Asymmetric even-harmonic tube warmth
                        const y = math.tanh(x + 0.12 * x * x);
                        s.* = y / drive * (1.0 + spec.saturation_drive * 0.25);
                    }
                    // Strip DC offset introduced by the asymmetric x^2 term
                    audio.processing.removeDcOffset(buf, 0.995);
                },
                .none => {},
            }
        }

        // 6. Divine Character Layer (subtle sub-octave chest resonance + gentle chorus shimmer)
        if (spec.divine_enabled) {
            applyDivineLayer(buf, sample_rate, spec.divine_sub_db, spec.divine_chorus_wet);
        }

        // 7. Spatial Room / Hall / Temple Reverb (zig-audio.Reverb)
        if (has_reverb) {
            const preset: audio.ReverbPreset = switch (spec.reverb_preset) {
                .small_room => .small_room,
                .medium_room => .medium_room,
                .large_hall => .large_hall,
                .cathedral => .cathedral,
                .plate => .plate,
                .none => .small_room,
            };
            var rev = try audio.Reverb.init(allocator, sample_rate);
            defer rev.deinit();
            var rparams = preset.getParams();
            rparams.wet = math.clamp(rev_wet, 0.0, 0.65);
            rparams.dry = 1.0 - rparams.wet * 0.45;
            rparams.predelay_ms = spec.reverb_predelay_ms;
            rev.setParams(rparams);
            const right = try allocator.dupe(f32, buf);
            defer allocator.free(right);
            rev.process(buf, right);
            for (0..buf.len) |i| buf[i] = (buf[i] + right[i]) * 0.5;
        }
    }

    // 8. Two-Pass EBU R128 LUFS Loudness Normalization (zig-audio.LoudnessMeter + RMS fallback)
    var gain_db: f32 = 0.0;
    var measured_lufs: f32 = -70.0;
    {
        var meter = try audio.LoudnessMeter.init(allocator, sample_rate, 1);
        defer meter.deinit();
        meter.process(buf);
        const res = meter.getResult();
        measured_lufs = res.integrated;

        // Short clips (<400ms) may not trigger an EBU R128 momentary block: fall back to RMS dBFS
        if (measured_lufs <= -65.0) {
            var sq: f64 = 0.0;
            for (buf) |s| sq += @as(f64, s) * @as(f64, s);
            const rms = @sqrt(sq / @as(f64, @floatFromInt(@max(buf.len, 1))));
            if (rms > 1e-6) measured_lufs = @floatCast(20.0 * @log10(rms));
        }
        if (measured_lufs > -60.0 and spec.loudness_lufs < 0.0) {
            gain_db = math.clamp(spec.loudness_lufs - measured_lufs, -18.0, 24.0);
            const lin = math.pow(f32, 10.0, gain_db / 20.0);
            for (buf) |*s| s.* *= lin;
        }
    }

    // 9. Safety Brickwall Limiter (zig-audio.BrickwallLimiter)
    var lim = audio.BrickwallLimiter.init(sample_rate);
    lim.setThreshold(spec.true_peak_db);
    lim.setCeiling(spec.true_peak_db);
    lim.setRelease(80.0);
    lim.process(buf);

    // Measure final peak & sanitize NaN/Inf
    var peak: f32 = 0.0;
    const ceiling_lin = math.pow(f32, 10.0, spec.true_peak_db / 20.0);
    for (buf) |*s| {
        if (!math.isFinite(s.*)) s.* = 0.0;
        s.* = math.clamp(s.*, -ceiling_lin, ceiling_lin);
        peak = @max(peak, @abs(s.*));
    }

    // 10. Clean silence trim with natural lead (15 ms) & release tail (80 ms)
    var start_idx: usize = 0;
    var end_idx: usize = buf.len;
    if (spec.trim_silence and buf.len > 64) {
        const thresh: f32 = 0.0025; // ~ -52 dBFS
        while (start_idx < buf.len and @abs(buf[start_idx]) < thresh) start_idx += 1;
        while (end_idx > start_idx and @abs(buf[end_idx - 1]) < thresh) end_idx -= 1;
        if (start_idx >= end_idx) {
            start_idx = 0;
            end_idx = @min(buf.len, sample_rate / 10);
        } else {
            const lead = sample_rate * 15 / 1000;
            const trail = sample_rate * 80 / 1000;
            start_idx = if (start_idx > lead) start_idx - lead else 0;
            end_idx = @min(buf.len, end_idx + trail);
        }
    }

    const out = try allocator.dupe(f32, buf[start_idx..end_idx]);
    errdefer allocator.free(out);

    // Tiny edge micro-fade (4 ms) to prevent any click on trim
    const fade = @min(out.len / 2, sample_rate * 4 / 1000);
    for (0..fade) |i| {
        const w = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(@max(fade, 1)));
        out[i] *= w;
        out[out.len - 1 - i] *= w;
    }

    // Measure final post-limiter LUFS accurately
    var final_lufs: f32 = measured_lufs + gain_db;
    {
        var post_meter = try audio.LoudnessMeter.init(allocator, sample_rate, 1);
        defer post_meter.deinit();
        post_meter.process(out);
        const post_res = post_meter.getResult();
        if (post_res.integrated > -65.0) final_lufs = post_res.integrated;
    }

    return .{
        .pcm = out,
        .report = .{
            .integrated_lufs = final_lufs,
            .true_peak_db = if (peak > 1e-9) 20.0 * @log10(peak) else -100.0,
            .gain_applied_db = gain_db,
        },
    };
}

/// Subtle sub-octave chest harmonic (envelope-gated & soft-saturated) + fractional-delay
/// smooth chorus shimmer for mythic/deity voices (Jupiter, Horus, Ch'ih-Yu, Q'nqüra, The Council).
fn applyDivineLayer(buf: []f32, sample_rate: u32, sub_db: f32, chorus_wet: f32) void {
    const sub_gain = math.pow(f32, 10.0, math.clamp(sub_db, -40.0, -10.0) / 20.0);
    const wet = math.clamp(chorus_wet, 0.0, 0.25);

    // Sub-octave divider via zero-crossing sign toggle + low-pass (~210 Hz) + smooth envelope gate
    var lp_in: f32 = 0.0;
    var lp_sub: f32 = 0.0;
    var env: f32 = 0.0;
    var prev_sign: bool = false;
    var toggle: f32 = 1.0;
    const sr_f: f32 = @floatFromInt(sample_rate);
    const alpha_lp = 1.0 - @exp(-2.0 * math.pi * 210.0 / sr_f);
    const alpha_env = 1.0 - @exp(-2.0 * math.pi * 18.0 / sr_f);

    // Fractional-delay micro-chorus ring buffer (max ~42 ms at 48 kHz, zero zipper artifacts)
    const max_delay = 2048;
    var ring: [max_delay]f32 = @splat(0.0);
    var rpos: usize = 0;

    for (0..buf.len) |i| {
        const x = buf[i];
        lp_in += alpha_lp * (x - lp_in);
        env += alpha_env * (@abs(lp_in) - env);
        const cur_sign = lp_in >= 0.0;
        if (cur_sign and !prev_sign) toggle = -toggle;
        prev_sign = cur_sign;
        const gate = math.clamp((env - 0.004) / 0.025, 0.0, 1.0);
        const raw_sub = math.tanh(lp_in * toggle * 1.4) * gate;
        lp_sub += alpha_lp * (raw_sub - lp_sub);

        ring[rpos] = x;
        const lfo = 0.5 + 0.5 * @sin(2.0 * math.pi * 0.42 * @as(f32, @floatFromInt(i)) / sr_f);
        const delay_f = math.clamp((11.5 + 4.5 * lfo) * sr_f / 1000.0, 1.0, @as(f32, max_delay - 3));
        const d0: usize = @intFromFloat(@floor(delay_f));
        const frac: f32 = delay_f - @floor(delay_f);
        const idx0 = (rpos + max_delay - d0) % max_delay;
        const idx1 = (rpos + max_delay - (d0 + 1)) % max_delay;
        const delayed = ring[idx0] * (1.0 - frac) + ring[idx1] * frac;
        rpos = (rpos + 1) % max_delay;

        buf[i] = x + lp_sub * sub_gain + delayed * wet;
    }
}

test "processChain masters audio cleanly within ceiling" {
    const a = std.testing.allocator;
    var raw: [12000]f32 = undefined;
    for (0..raw.len) |i| {
        const t = @as(f32, @floatFromInt(i)) / 24000.0;
        raw[i] = 0.25 * @sin(2.0 * math.pi * 160.0 * t);
    }
    const res = try processChain(a, &raw, 24000, .{
        .reverb_preset = .small_room,
        .reverb_wet = 0.12,
        .divine_enabled = true,
        .loudness_lufs = -16.0,
        .true_peak_db = -1.0,
    }, null);
    defer a.free(res.pcm);
    try std.testing.expect(res.pcm.len > 0);
    try std.testing.expect(res.report.true_peak_db <= -0.95);

    // Bypass mode (`enabled = false`) still normalizes/clamps safely without reverb tail
    const dry = try processChain(a, &raw, 24000, .{
        .enabled = false,
        .trim_silence = false,
        .loudness_lufs = -16.0,
        .true_peak_db = -1.0,
    }, null);
    defer a.free(dry.pcm);
    try std.testing.expectEqual(raw.len, dry.pcm.len);
    try std.testing.expect(dry.report.true_peak_db <= -0.95);

    // Non-finite samples must not poison the IIR DC blocker or output audio
    raw[100] = math.nan(f32);
    raw[200] = math.inf(f32);
    const clean = try processChain(a, &raw, 24000, .{ .trim_silence = false }, null);
    defer a.free(clean.pcm);
    var energy: f64 = 0.0;
    for (clean.pcm) |s| {
        try std.testing.expect(math.isFinite(s));
        energy += @as(f64, s) * @as(f64, s);
    }
    try std.testing.expect(energy > 1.0);
}
