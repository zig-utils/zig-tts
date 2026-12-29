//! Multi-Speaker Scene & Dialogue Mixer (`tts dialogue` / `POST /api/dialogue`):
//! Synthesizes dramatic back-and-forth scenes across multiple characters (e.g. Jupiter, Horus,
//! Marcus, Lyra), applies constant-power stereo panning (`pan` in `-1.0..+1.0`), supports natural
//! inter-turn pauses or negative overlap for crisp banter, performs unified brickwall limiting,
//! and emits both mono/stereo WAV and synchronized multi-speaker WebVTT (`<v Name>...`) captions.
const std = @import("std");
const math = std.math;
const audio = @import("audio");
const engine_mod = @import("../engine/Engine.zig");
const voice_mod = @import("../voice/Voice.zig");
const vocab = @import("../g2p/vocab.zig");
const markup = @import("../g2p/markup.zig");
const master = @import("../fx/master.zig");

pub const DialogueTurn = struct {
    voice: []u8,
    speaker_label: []u8,
    text: []u8,
    style: ?[]u8 = null,
    locale: ?vocab.Locale = null,
    speed: f32 = 0.0,
    pitch_semitones: f32 = 0.0,
    seed: u64 = 1,
    pan: f32 = 0.0, // -1.0 (left) .. 0.0 (center) .. +1.0 (right)
    gain: f32 = 1.0,
    pause_after_ms: i32 = 320, // negative values overlap the next speaker slightly!
};

pub const DialogueScript = struct {
    sample_rate: u32 = 24000,
    stereo: bool = true,
    turns: []DialogueTurn,

    pub fn deinit(self: *DialogueScript, a: std.mem.Allocator) void {
        for (self.turns) |t| {
            a.free(t.voice);
            a.free(t.speaker_label);
            a.free(t.text);
            if (t.style) |s| a.free(s);
        }
        a.free(self.turns);
        self.* = undefined;
    }
};

pub const TurnTiming = struct {
    speaker: []u8,
    text: []u8,
    start_ms: u32,
    end_ms: u32,
};

pub const DialogueResult = struct {
    samples: []f32, // interleaved stereo (2 * frames) if channels == 2, else mono
    sample_rate: u32,
    channels: u8,
    timings: []TurnTiming,

    pub fn deinit(self: *DialogueResult, a: std.mem.Allocator) void {
        a.free(self.samples);
        for (self.timings) |t| {
            a.free(t.speaker);
            a.free(t.text);
        }
        a.free(self.timings);
        self.* = undefined;
    }

    pub fn durationMs(self: *const DialogueResult) u64 {
        const ch = @max(@as(usize, self.channels), 1);
        const frames = self.samples.len / ch;
        return @as(u64, frames) * 1000 / @max(@as(u64, self.sample_rate), 1);
    }

    /// Encode rendered mono or stereo dialogue into standard 16-bit PCM WAV via `zig-audio`.
    pub fn encodeWav(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        return self.encodeFormat(allocator, .wav_s16);
    }

    /// Encode rendered mono or stereo dialogue into WAV (s16/f32), FLAC, or raw PCM (s16/f32).
    pub fn encodeFormat(self: *const DialogueResult, allocator: std.mem.Allocator, format: master.OutputFormat) ![]u8 {
        const ch = @max(@as(usize, self.channels), 1);
        const sr: u32 = if (self.sample_rate == 0) 24000 else self.sample_rate;
        const frames = self.samples.len / ch;
        switch (format) {
            .wav_s16, .wav_f32 => {
                var frame = try audio.AudioFrame.init(allocator, frames, if (format == .wav_f32) .f32le else .s16le, @intCast(ch), sr);
                defer frame.deinit();
                for (0..frames) |i| {
                    for (0..ch) |c| {
                        const raw = self.samples[i * ch + c];
                        const clean = if (math.isFinite(raw)) math.clamp(raw, -1.0, 1.0) else 0.0;
                        frame.setSampleF32(i, @intCast(c), clean);
                    }
                }
                return audio.wav.encode(allocator, &frame);
            },
            .flac => {
                const samples_i32 = try allocator.alloc(i32, self.samples.len);
                defer allocator.free(samples_i32);
                for (self.samples, 0..) |s, i| {
                    const clean = if (math.isFinite(s)) math.clamp(s, -1.0, 1.0) else 0.0;
                    samples_i32[i] = @intFromFloat(@round(clean * 32767.0));
                }
                var writer = try audio.FlacWriter.init(allocator, @intCast(ch), sr, 16);
                defer writer.deinit();
                try writer.writeSamples(samples_i32);
                return writer.finalize();
            },
            .pcm_s16 => {
                const out = try allocator.alloc(u8, self.samples.len * 2);
                for (self.samples, 0..) |s, i| {
                    const clean = if (math.isFinite(s)) math.clamp(s, -1.0, 1.0) else 0.0;
                    const v: i16 = @intFromFloat(math.clamp(@round(clean * 32767.0), -32768.0, 32767.0));
                    std.mem.writeInt(i16, out[i * 2 ..][0..2], v, .little);
                }
                return out;
            },
            .pcm_f32 => {
                const out = try allocator.alloc(u8, self.samples.len * 4);
                for (self.samples, 0..) |s, i| {
                    const clean: f32 = if (math.isFinite(s)) math.clamp(s, -1.0, 1.0) else 0.0;
                    std.mem.writeInt(u32, out[i * 4 ..][0..4], @bitCast(clean), .little);
                }
                return out;
            },
            .wav_adpcm => {
                // Downmix to mono if stereo since IMA-ADPCM encoder is mono
                if (ch == 1) return master.encode(allocator, self.samples, sr, .wav_adpcm);
                const mono = try allocator.alloc(f32, frames);
                defer allocator.free(mono);
                for (0..frames) |i| mono[i] = (self.samples[i * 2] + self.samples[i * 2 + 1]) * 0.5;
                return master.encode(allocator, mono, sr, .wav_adpcm);
            },
            .aiff => {
                var frame = try audio.AudioFrame.init(allocator, frames, .s16le, @intCast(ch), sr);
                defer frame.deinit();
                for (0..frames) |i| {
                    for (0..ch) |c| {
                        const raw = self.samples[i * ch + c];
                        const clean = if (math.isFinite(raw)) math.clamp(raw, -1.0, 1.0) else 0.0;
                        frame.setSampleF32(i, @intCast(c), clean);
                    }
                }
                return audio.aiff.encode(allocator, &frame);
            },
        }
    }

    /// Render synchronized multi-speaker WebVTT (`WEBVTT` with `<v Speaker>` voice tags),
    /// stripping SSML/IPA markup and escaping WebVTT special characters.
    pub fn renderWebVtt(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        try out.appendSlice(allocator, "WEBVTT\n\n");
        var buf: [128]u8 = undefined;
        for (self.timings) |t| {
            const clean = try markup.stripMarkup(allocator, t.text);
            defer allocator.free(clean);
            const s_tot = t.start_ms / 1000;
            const e_tot = t.end_ms / 1000;
            const hdr = try std.fmt.bufPrint(&buf, "{d:0>2}:{d:0>2}:{d:0>2}.{d:0>3} --> {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}\n<v ", .{
                s_tot / 3600,
                (s_tot % 3600) / 60,
                s_tot % 60,
                t.start_ms % 1000,
                e_tot / 3600,
                (e_tot % 3600) / 60,
                e_tot % 60,
                t.end_ms % 1000,
            });
            try out.appendSlice(allocator, hdr);
            for (t.speaker) |c| {
                if (c != '<' and c != '>' and c != '&') try out.append(allocator, c);
            }
            try out.append(allocator, '>');
            for (clean) |c| switch (c) {
                '&' => try out.appendSlice(allocator, "&amp;"),
                '<' => try out.appendSlice(allocator, "&lt;"),
                '>' => try out.appendSlice(allocator, "&gt;"),
                else => try out.append(allocator, c),
            };
            try out.appendSlice(allocator, "\n\n");
        }
        return out.toOwnedSlice(allocator);
    }

    /// Render synchronized SubRip (`.srt`) captions (`HH:MM:SS,mmm --> HH:MM:SS,mmm`) with clean text.
    pub fn renderSrt(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        var buf: [128]u8 = undefined;
        for (self.timings, 0..) |t, idx| {
            const clean = try markup.stripMarkup(allocator, t.text);
            defer allocator.free(clean);
            const s_tot = t.start_ms / 1000;
            const e_tot = t.end_ms / 1000;
            const hdr = try std.fmt.bufPrint(&buf, "{d}\n{d:0>2}:{d:0>2}:{d:0>2},{d:0>3} --> {d:0>2}:{d:0>2}:{d:0>2},{d:0>3}\n", .{
                idx + 1,
                s_tot / 3600,
                (s_tot % 3600) / 60,
                s_tot % 60,
                t.start_ms % 1000,
                e_tot / 3600,
                (e_tot % 3600) / 60,
                e_tot % 60,
                t.end_ms % 1000,
            });
            try out.appendSlice(allocator, hdr);
            try out.appendSlice(allocator, t.speaker);
            try out.appendSlice(allocator, ": ");
            try out.appendSlice(allocator, clean);
            try out.appendSlice(allocator, "\n\n");
        }
        return out.toOwnedSlice(allocator);
    }
};

pub fn parseScriptJson(allocator: std.mem.Allocator, json_bytes: []const u8) !DialogueScript {
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, json_bytes, .{}) catch return error.InvalidScript;
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidScript;
    const root = parsed.value.object;

    const sr: u32 = if (root.get("sample_rate")) |v| (if (v == .integer and v.integer >= 8000 and v.integer <= 96000) @intCast(v.integer) else 24000) else 24000;
    const stereo: bool = if (root.get("stereo")) |v| (if (v == .bool) v.bool else true) else true;
    const turns_v = root.get("turns") orelse return error.InvalidScript;
    if (turns_v != .array or turns_v.array.items.len == 0) return error.InvalidScript;

    var turns: std.ArrayList(DialogueTurn) = .empty;
    errdefer {
        for (turns.items) |t| {
            allocator.free(t.voice);
            allocator.free(t.speaker_label);
            allocator.free(t.text);
            if (t.style) |s| allocator.free(s);
        }
        turns.deinit(allocator);
    }

    for (turns_v.array.items) |item| {
        if (item != .object) continue;
        const o = item.object;
        const vv = o.get("voice") orelse continue;
        const tv = o.get("text") orelse continue;
        if (vv != .string or tv != .string or tv.string.len == 0) continue;
        const label = if (o.get("speaker")) |sv| (if (sv == .string and sv.string.len > 0) sv.string else vv.string) else vv.string;
        const style: ?[]u8 = if (o.get("style")) |sv| (if (sv == .string) try allocator.dupe(u8, sv.string) else null) else null;
        errdefer if (style) |s| allocator.free(s);
        const loc: ?vocab.Locale = if (o.get("locale")) |lv| (if (lv == .string) vocab.Locale.parse(lv.string) else null) else null;
        const raw_speed: f32 = if (o.get("speed")) |sv| switch (sv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        } else 0.0;
        const speed: f32 = if (math.isFinite(raw_speed) and raw_speed > 0.0) math.clamp(raw_speed, 0.4, 2.5) else 0.0;
        const pitch_v = o.get("pitch_semitones") orelse o.get("pitch");
        const raw_pitch: f32 = if (pitch_v) |pv| switch (pv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        } else 0.0;
        const pitch_st: f32 = if (math.isFinite(raw_pitch)) math.clamp(raw_pitch, -12.0, 12.0) else 0.0;
        const seed: u64 = if (o.get("seed")) |sv| (if (sv == .integer and sv.integer > 0) @intCast(sv.integer) else 1) else 1;
        const raw_pan: f32 = if (o.get("pan")) |pv| switch (pv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        } else 0.0;
        const pan: f32 = if (math.isFinite(raw_pan)) math.clamp(raw_pan, -1.0, 1.0) else 0.0;
        const raw_gain: f32 = if (o.get("gain")) |gv| switch (gv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 1.0,
        } else 1.0;
        const gain: f32 = if (math.isFinite(raw_gain)) math.clamp(raw_gain, 0.1, 2.0) else 1.0;
        const pause_ms: i32 = if (o.get("pause_after_ms")) |pv| (if (pv == .integer) @intCast(math.clamp(pv.integer, -800, 5000)) else 320) else 320;

        const voice_copy = try allocator.dupe(u8, vv.string);
        errdefer allocator.free(voice_copy);
        const label_copy = try allocator.dupe(u8, label);
        errdefer allocator.free(label_copy);
        const text_copy = try allocator.dupe(u8, tv.string);
        errdefer allocator.free(text_copy);

        try turns.append(allocator, .{
            .voice = voice_copy,
            .speaker_label = label_copy,
            .text = text_copy,
            .style = style,
            .locale = loc,
            .speed = speed,
            .pitch_semitones = pitch_st,
            .seed = seed,
            .pan = pan,
            .gain = gain,
            .pause_after_ms = pause_ms,
        });
    }
    if (turns.items.len == 0) return error.InvalidScript;

    return .{
        .sample_rate = sr,
        .stereo = stereo,
        .turns = try turns.toOwnedSlice(allocator),
    };
}

/// Synthesize and mix a multi-speaker dialogue script into mono or constant-power stereo PCM.
pub fn renderDialogue(
    allocator: std.mem.Allocator,
    engine: *const engine_mod.TtsEngine,
    script: *const DialogueScript,
    engine_override: voice_mod.EnginePreference,
) !DialogueResult {
    return renderDialogueWithIo(allocator, null, engine, script, engine_override);
}

/// Like `renderDialogue`, additionally allowing `turn.voice` to reference `.voice.json` / `.zvoice`
/// files on disk when `io_opt` is provided.
pub fn renderDialogueWithIo(
    allocator: std.mem.Allocator,
    io_opt: ?std.Io,
    engine: *const engine_mod.TtsEngine,
    script: *const DialogueScript,
    engine_override: voice_mod.EnginePreference,
) !DialogueResult {
    const sr = script.sample_rate;
    const ch: u8 = if (script.stereo) 2 else 1;
    var mix: std.ArrayList(f32) = .empty;
    errdefer mix.deinit(allocator);
    var timings: std.ArrayList(TurnTiming) = .empty;
    errdefer {
        for (timings.items) |t| {
            allocator.free(t.speaker);
            allocator.free(t.text);
        }
        timings.deinit(allocator);
    }

    var cursor_frame: usize = 0;

    for (script.turns) |turn| {
        var v = engine.loadPresetVoice(turn.voice) catch |err| blk: {
            const io = io_opt orelse return err;
            const f = std.Io.Dir.cwd().openFile(io, turn.voice, .{}) catch return err;
            defer f.close(io);
            const st = f.stat(io) catch return err;
            if (st.size == 0 or st.size > 16 * 1024 * 1024) return error.InvalidVoice;
            const raw = try allocator.alloc(u8, @intCast(st.size));
            defer allocator.free(raw);
            const n = try f.readPositionalAll(io, raw, 0);
            break :blk try engine.loadVoiceBytes(raw[0..n]);
        };
        defer v.deinit(allocator);

        var res = try engine.synthesize(&v, turn.text, .{
            .engine = engine_override,
            .locale = turn.locale,
            .style = turn.style,
            .speed = turn.speed,
            .pitch_semitones = turn.pitch_semitones,
            .seed = turn.seed,
            .sample_rate = sr,
        });
        defer res.deinit(allocator);

        const clip_frames = res.samples.len;
        const end_frame = cursor_frame + clip_frames;
        const needed = end_frame * ch;
        if (mix.items.len < needed) {
            try mix.appendNTimes(allocator, 0.0, needed - mix.items.len);
        }

        // Constant-power stereo pan law (`angle = (pan + 1) * pi / 4`)
        const angle = (math.clamp(turn.pan, -1.0, 1.0) + 1.0) * (math.pi * 0.25);
        const g_l: f32 = @cos(angle) * turn.gain;
        const g_r: f32 = @sin(angle) * turn.gain;

        if (ch == 2) {
            for (0..clip_frames) |i| {
                const dst = (cursor_frame + i) * 2;
                const s = res.samples[i];
                mix.items[dst] += s * g_l;
                mix.items[dst + 1] += s * g_r;
            }
        } else {
            for (0..clip_frames) |i| {
                mix.items[cursor_frame + i] += res.samples[i] * turn.gain;
            }
        }

        const start_ms: u32 = @intCast(@as(u64, cursor_frame) * 1000 / sr);
        const end_ms: u32 = @intCast(@as(u64, end_frame) * 1000 / sr);
        try timings.append(allocator, .{
            .speaker = try allocator.dupe(u8, if (std.mem.eql(u8, turn.speaker_label, turn.voice)) v.name else turn.speaker_label),
            .text = try allocator.dupe(u8, turn.text),
            .start_ms = start_ms,
            .end_ms = end_ms,
        });

        const pause_frames: isize = @divTrunc(@as(isize, turn.pause_after_ms) * @as(isize, @intCast(sr)), 1000);
        const next_i = @as(isize, @intCast(end_frame)) + pause_frames;
        cursor_frame = if (next_i > 0) @intCast(next_i) else 0;
    }

    // Per-channel brickwall peak limiter (-1.0 dBFS = 0.891) so overlapping banter never clips
    // without dimming non-overlapping turns across the rest of the scene.
    const ceiling: f32 = 0.891;
    var peak: f32 = 0.0;
    for (mix.items) |s| peak = @max(peak, @abs(s));
    if (peak > ceiling) {
        if (ch == 1) {
            var lim = audio.BrickwallLimiter.init(sr);
            lim.setThreshold(-1.0);
            lim.setCeiling(-1.0);
            lim.setRelease(80.0);
            lim.process(mix.items);
        } else {
            const total_frames = mix.items.len / 2;
            const left = try allocator.alloc(f32, total_frames);
            defer allocator.free(left);
            const right = try allocator.alloc(f32, total_frames);
            defer allocator.free(right);
            for (0..total_frames) |i| {
                left[i] = mix.items[i * 2];
                right[i] = mix.items[i * 2 + 1];
            }
            var lim_l = audio.BrickwallLimiter.init(sr);
            lim_l.setThreshold(-1.0);
            lim_l.setCeiling(-1.0);
            lim_l.setRelease(80.0);
            lim_l.process(left);
            var lim_r = audio.BrickwallLimiter.init(sr);
            lim_r.setThreshold(-1.0);
            lim_r.setCeiling(-1.0);
            lim_r.setRelease(80.0);
            lim_r.process(right);
            for (0..total_frames) |i| {
                mix.items[i * 2] = left[i];
                mix.items[i * 2 + 1] = right[i];
            }
        }
        for (mix.items) |*s| {
            if (!math.isFinite(s.*)) s.* = 0.0;
            s.* = math.clamp(s.*, -ceiling, ceiling);
        }
    }

    return .{
        .samples = try mix.toOwnedSlice(allocator),
        .sample_rate = sr,
        .channels = ch,
        .timings = try timings.toOwnedSlice(allocator),
    };
}

test "renderDialogue mixes stereo multi-speaker scene with WebVTT speaker tags" {
    const a = std.testing.allocator;
    const raw =
        \\{"sample_rate":24000,"stereo":true,"turns":[
        \\  {"voice":"settlers.jupiter","speaker":"Jupiter","text":"<emphasis>Rome</emphasis> shall prevail!","pan":-0.5,"pause_after_ms":200},
        \\  {"voice":"settlers.horus","speaker":"Horus","text":"Only beneath [the sun](/ðə sʌn/).","pan":0.5,"pause_after_ms":0}
        \\]}
    ;
    var script = try parseScriptJson(a, raw);
    defer script.deinit(a);

    var eng = try engine_mod.TtsEngine.init(a, .{});
    defer eng.deinit();

    var res = try renderDialogue(a, &eng, &script, .formant);
    defer res.deinit(a);
    try std.testing.expectEqual(@as(u8, 2), res.channels);
    try std.testing.expectEqual(@as(usize, 2), res.timings.len);
    try std.testing.expect(res.timings[1].start_ms >= res.timings[0].end_ms);

    const wav = try res.encodeWav(a);
    defer a.free(wav);
    try std.testing.expect(audio.wav.isWav(wav));

    const flac = try res.encodeFormat(a, .flac);
    defer a.free(flac);
    try std.testing.expectEqualStrings("fLaC", flac[0..4]);

    const vtt = try res.renderWebVtt(a);
    defer a.free(vtt);
    try std.testing.expect(std.mem.indexOf(u8, vtt, "<v Jupiter>Rome shall prevail!") != null);
    try std.testing.expect(std.mem.indexOf(u8, vtt, "<v Horus>Only beneath the sun.") != null);

    const srt = try res.renderSrt(a);
    defer a.free(srt);
    try std.testing.expect(std.mem.indexOf(u8, srt, "1\n00:00:00,000 -->") != null);
    try std.testing.expect(std.mem.indexOf(u8, srt, "Jupiter: Rome shall prevail!") != null);
}
