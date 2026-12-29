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

pub const DialogueTurn = struct {
    voice: []u8,
    speaker_label: []u8,
    text: []u8,
    style: ?[]u8 = null,
    locale: ?vocab.Locale = null,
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

    /// Encode rendered mono or stereo dialogue into standard 16-bit PCM WAV via `zig-audio`.
    pub fn encodeWav(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        const frames = self.samples.len / @max(@as(usize, self.channels), 1);
        var frame = try audio.AudioFrame.init(allocator, frames, .s16le, self.channels, self.sample_rate);
        defer frame.deinit();
        for (0..frames) |i| {
            for (0..self.channels) |ch| {
                frame.setSampleF32(i, @intCast(ch), math.clamp(self.samples[i * self.channels + ch], -1.0, 1.0));
            }
        }
        return audio.wav.encode(allocator, &frame);
    }

    /// Render synchronized multi-speaker WebVTT (`WEBVTT` with `<v Speaker>` voice tags).
    pub fn renderWebVtt(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        try out.appendSlice(allocator, "WEBVTT\n\n");
        var buf: [128]u8 = undefined;
        for (self.timings) |t| {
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
            try out.appendSlice(allocator, t.speaker);
            try out.append(allocator, '>');
            try out.appendSlice(allocator, t.text);
            try out.appendSlice(allocator, "\n\n");
        }
        return out.toOwnedSlice(allocator);
    }

    /// Render synchronized SubRip (`.srt`) captions (`HH:MM:SS,mmm --> HH:MM:SS,mmm`).
    pub fn renderSrt(self: *const DialogueResult, allocator: std.mem.Allocator) ![]u8 {
        var out: std.ArrayList(u8) = .empty;
        errdefer out.deinit(allocator);
        var buf: [128]u8 = undefined;
        for (self.timings, 0..) |t, idx| {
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
            try out.appendSlice(allocator, t.text);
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
        const loc: ?vocab.Locale = if (o.get("locale")) |lv| (if (lv == .string) vocab.Locale.parse(lv.string) else null) else null;
        const pan: f32 = if (o.get("pan")) |pv| switch (pv) {
            .float => |f| math.clamp(@as(f32, @floatCast(f)), -1.0, 1.0),
            .integer => |n| math.clamp(@as(f32, @floatFromInt(n)), -1.0, 1.0),
            else => 0.0,
        } else 0.0;
        const gain: f32 = if (o.get("gain")) |gv| switch (gv) {
            .float => |f| math.clamp(@as(f32, @floatCast(f)), 0.1, 2.0),
            .integer => |n| math.clamp(@as(f32, @floatFromInt(n)), 0.1, 2.0),
            else => 1.0,
        } else 1.0;
        const pause_ms: i32 = if (o.get("pause_after_ms")) |pv| (if (pv == .integer) @intCast(math.clamp(pv.integer, -800, 5000)) else 320) else 320;

        try turns.append(allocator, .{
            .voice = try allocator.dupe(u8, vv.string),
            .speaker_label = try allocator.dupe(u8, label),
            .text = try allocator.dupe(u8, tv.string),
            .style = style,
            .locale = loc,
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
        var v = try engine.loadPresetVoice(turn.voice);
        defer v.deinit(allocator);

        var res = try engine.synthesize(&v, turn.text, .{
            .engine = engine_override,
            .locale = turn.locale,
            .style = turn.style,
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

    // Soft safety ceiling limiter (-1.0 dBFS = 0.891) so overlapping banter never clips
    const ceiling: f32 = 0.891;
    var peak: f32 = 0.0;
    for (mix.items) |s| peak = @max(peak, @abs(s));
    if (peak > ceiling) {
        const scale = ceiling / peak;
        for (mix.items) |*s| s.* *= scale;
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
        \\  {"voice":"settlers.jupiter","speaker":"Jupiter","text":"Rome shall prevail!","pan":-0.5,"pause_after_ms":200},
        \\  {"voice":"settlers.horus","speaker":"Horus","text":"Only beneath the sun.","pan":0.5,"pause_after_ms":0}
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

    const vtt = try res.renderWebVtt(a);
    defer a.free(vtt);
    try std.testing.expect(std.mem.indexOf(u8, vtt, "<v Jupiter>") != null);
    try std.testing.expect(std.mem.indexOf(u8, vtt, "<v Horus>") != null);

    const srt = try res.renderSrt(a);
    defer a.free(srt);
    try std.testing.expect(std.mem.indexOf(u8, srt, "1\n00:00:00,000 -->") != null);
    try std.testing.expect(std.mem.indexOf(u8, srt, "Jupiter: Rome shall prevail!") != null);
}
