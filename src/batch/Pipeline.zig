//! Incremental Batch Game Asset Compiler (`tts batch`):
//! Reads a JSON dialogue manifest, computes SHA-256 content-addressed cache keys per cue,
//! skips unchanged assets, synthesizes & masters updated lines, writes multi-format audio files
//! (`flac`, `wav`, `adpcm`), and emits a web/native cue `manifest.json`.
const std = @import("std");
const engine_mod = @import("../engine/Engine.zig");
const voice_mod = @import("../voice/Voice.zig");
const pack = @import("../voice/pack.zig");
const vocab = @import("../g2p/vocab.zig");
const markup = @import("../g2p/markup.zig");
const master = @import("../fx/master.zig");

pub const BatchEntry = struct {
    id: []u8,
    voice: []u8,
    locale: ?vocab.Locale = null,
    style: ?[]u8 = null,
    text: []u8,
    speed: f32 = 0.0,
    pitch_semitones: f32 = 0.0,
    seed: u64 = 1,
};

pub const BatchManifest = struct {
    sample_rate: u32 = 24000,
    formats: []master.OutputFormat,
    out_dir: []u8,
    manifest_out: []u8,
    emit_vtt: bool = false,
    emit_srt: bool = false,
    entries: []BatchEntry,

    pub fn deinit(self: *BatchManifest, a: std.mem.Allocator) void {
        a.free(self.formats);
        a.free(self.out_dir);
        a.free(self.manifest_out);
        for (self.entries) |e| {
            a.free(e.id);
            a.free(e.voice);
            if (e.style) |s| a.free(s);
            a.free(e.text);
        }
        a.free(self.entries);
        self.* = undefined;
    }
};

pub const BatchSummary = struct {
    total: usize = 0,
    generated: usize = 0,
    cached: usize = 0,
    bytes_written: usize = 0,
    total_duration_ms: u64 = 0,
};

pub fn parseManifest(allocator: std.mem.Allocator, json_bytes: []const u8) !BatchManifest {
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, json_bytes, .{}) catch return error.InvalidManifest;
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidManifest;
    const obj = parsed.value.object;

    const sr: u32 = if (obj.get("sample_rate")) |v| (if (v == .integer and v.integer >= 8000 and v.integer <= 96000) @intCast(v.integer) else 24000) else 24000;
    const out_dir = try allocator.dupe(u8, if (obj.get("out_dir")) |v| (if (v == .string) v.string else "voices_out") else "voices_out");
    errdefer allocator.free(out_dir);
    const manifest_out = try allocator.dupe(u8, if (obj.get("manifest_out")) |v| (if (v == .string) v.string else "voices_out/manifest.json") else "voices_out/manifest.json");
    errdefer allocator.free(manifest_out);
    const emit_vtt = if (obj.get("vtt")) |v| (v == .bool and v.bool) else false;
    const emit_srt = if (obj.get("srt")) |v| (v == .bool and v.bool) else false;

    var fmts: std.ArrayList(master.OutputFormat) = .empty;
    errdefer fmts.deinit(allocator);
    if (obj.get("formats")) |fv| {
        if (fv == .array) {
            for (fv.array.items) |it| {
                if (it == .string) {
                    if (master.OutputFormat.parse(it.string)) |f| {
                        try fmts.append(allocator, f);
                    } else |_| {}
                }
            }
        }
    }
    if (fmts.items.len == 0) try fmts.append(allocator, .wav_s16);

    const entries_v = obj.get("entries") orelse return error.InvalidManifest;
    if (entries_v != .array) return error.InvalidManifest;

    var entries: std.ArrayList(BatchEntry) = .empty;
    errdefer {
        for (entries.items) |e| {
            allocator.free(e.id);
            allocator.free(e.voice);
            if (e.style) |s| allocator.free(s);
            allocator.free(e.text);
        }
        entries.deinit(allocator);
    }

    var seen_ids = std.StringHashMap(void).init(allocator);
    defer seen_ids.deinit();

    for (entries_v.array.items) |item| {
        if (item != .object) continue;
        const eo = item.object;
        const id_v = eo.get("id") orelse continue;
        const voice_v = eo.get("voice") orelse continue;
        const text_v = eo.get("text") orelse continue;
        if (id_v != .string or voice_v != .string or text_v != .string) continue;
        if (seen_ids.contains(id_v.string)) return error.DuplicateEntryId;
        const loc: ?vocab.Locale = if (eo.get("locale")) |lv| (if (lv == .string) vocab.Locale.parse(lv.string) else null) else null;
        const style: ?[]u8 = if (eo.get("style")) |sv| (if (sv == .string) try allocator.dupe(u8, sv.string) else null) else null;
        errdefer if (style) |s| allocator.free(s);
        const id_copy = try allocator.dupe(u8, id_v.string);
        errdefer allocator.free(id_copy);
        const voice_copy = try allocator.dupe(u8, voice_v.string);
        errdefer allocator.free(voice_copy);
        const text_copy = try allocator.dupe(u8, text_v.string);
        errdefer allocator.free(text_copy);
        const raw_speed: f32 = if (eo.get("speed")) |sv| switch (sv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        } else 0.0;
        const speed: f32 = if (std.math.isFinite(raw_speed) and raw_speed > 0.0)
            std.math.clamp(raw_speed, 0.4, 2.5)
        else
            0.0;
        const pitch_v = eo.get("pitch_semitones") orelse eo.get("pitch");
        const raw_pitch: f32 = if (pitch_v) |pv| switch (pv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        } else 0.0;
        const pitch_st: f32 = if (std.math.isFinite(raw_pitch)) std.math.clamp(raw_pitch, -12.0, 12.0) else 0.0;
        const seed: u64 = if (eo.get("seed")) |sv| (if (sv == .integer and sv.integer > 0) @intCast(sv.integer) else 1) else 1;
        try seen_ids.put(id_copy, {});
        try entries.append(allocator, .{
            .id = id_copy,
            .voice = voice_copy,
            .locale = loc,
            .style = style,
            .text = text_copy,
            .speed = speed,
            .pitch_semitones = pitch_st,
            .seed = seed,
        });
    }

    return .{
        .sample_rate = sr,
        .formats = try fmts.toOwnedSlice(allocator),
        .out_dir = out_dir,
        .manifest_out = manifest_out,
        .emit_vtt = emit_vtt,
        .emit_srt = emit_srt,
        .entries = try entries.toOwnedSlice(allocator),
    };
}

/// Compute a deterministic SHA-256 hex digest identifying a batch entry's exact synthesis inputs.
pub fn entryCacheHex(entry: BatchEntry, voice_json: []const u8, sample_rate: u32) [64]u8 {
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    hasher.update("zig-tts-batch-v4|");
    hasher.update(entry.id);
    hasher.update("|");
    hasher.update(entry.voice);
    hasher.update("|");
    if (entry.locale) |l| hasher.update(l.code());
    hasher.update("|");
    if (entry.style) |s| hasher.update(s);
    hasher.update("|");
    hasher.update(entry.text);
    hasher.update("|");
    hasher.update(voice_json);
    var extra: [20]u8 = undefined;
    const norm_speed: f32 = if (entry.speed == 0.0) 0.0 else entry.speed;
    const norm_pitch: f32 = if (entry.pitch_semitones == 0.0) 0.0 else entry.pitch_semitones;
    std.mem.writeInt(u32, extra[0..4], sample_rate, .little);
    std.mem.writeInt(u32, extra[4..8], @bitCast(norm_speed), .little);
    std.mem.writeInt(u32, extra[8..12], @bitCast(norm_pitch), .little);
    std.mem.writeInt(u64, extra[12..20], entry.seed, .little);
    hasher.update(&extra);
    var raw: [32]u8 = undefined;
    hasher.final(&raw);
    return std.fmt.bytesToHex(raw, .lower);
}

fn sanitizeFileId(allocator: std.mem.Allocator, id: []const u8) ![]u8 {
    var out = try allocator.alloc(u8, @max(id.len, 1));
    if (id.len == 0) {
        out[0] = '_';
        return out;
    }
    for (id, 0..) |c, i| {
        const safe = (std.ascii.isAlphanumeric(c) or c == '-' or c == '_' or c == '.');
        out[i] = if (safe) c else '_';
    }
    // Prevent path traversal segments (`..`) or leading/trailing dots
    if (out[0] == '.') out[0] = '_';
    if (out[out.len - 1] == '.') out[out.len - 1] = '_';
    var i: usize = 1;
    while (i < out.len) : (i += 1) {
        if (out[i] == '.' and out[i - 1] == '.') out[i] = '_';
    }
    return out;
}

/// Choose a unique file suffix for `fmt` inside `all_formats` so formats sharing an extension
/// (e.g. `wav_s16` + `wav_adpcm` or `wav_f32`) never clobber each other on disk.
pub fn formatFileSuffix(fmt: master.OutputFormat, all_formats: []const master.OutputFormat) []const u8 {
    var ext_count: usize = 0;
    const ext = fmt.extension();
    for (all_formats) |other| {
        if (std.mem.eql(u8, other.extension(), ext)) ext_count += 1;
    }
    if (ext_count <= 1) return ext;
    return switch (fmt) {
        .wav_s16 => "wav",
        .wav_f32 => "f32.wav",
        .wav_adpcm => "adpcm.wav",
        .flac => "flac",
        .pcm_s16 => "pcm",
        .pcm_f32 => "f32.pcm",
        .aiff => "aiff",
    };
}

/// Compute a 16-bin normalized RMS lip-sync envelope (`0..100`) across a PCM clip so game
/// portraits can animate mouth movement directly from `manifest.json`.
pub fn computeLipSyncEnvelope(pcm: []const f32) [16]u8 {
    var env: [16]u8 = @splat(0);
    if (pcm.len == 0) return env;
    var rms_vals: [16]f32 = @splat(0.0);
    var max_rms: f32 = 1e-6;
    for (0..16) |b| {
        const s0 = b * pcm.len / 16;
        const s1 = @max(s0 + 1, (b + 1) * pcm.len / 16);
        var sq: f64 = 0.0;
        for (pcm[s0..@min(s1, pcm.len)]) |raw_v| {
            const v: f64 = if (std.math.isFinite(raw_v)) raw_v else 0.0;
            sq += v * v;
        }
        const r: f32 = @floatCast(@sqrt(sq / @as(f64, @floatFromInt(@max(s1 - s0, 1)))));
        rms_vals[b] = r;
        if (r > max_rms) max_rms = r;
    }
    for (0..16) |b| {
        const norm = std.math.clamp(rms_vals[b] / max_rms, 0.0, 1.0);
        env[b] = @intFromFloat(@round(norm * 100.0));
    }
    return env;
}

/// Format a minimal WebVTT subtitle file (`00:00:00.000 --> HH:MM:SS.mmm`) for a voice cue,
/// stripping inline SSML and Misaki IPA markup so captions stay human-readable.
fn writeWebVttFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8, dur_ms: u32, text: []const u8) !usize {
    const clean = try markup.stripMarkup(allocator, text);
    defer allocator.free(clean);
    const total_s = dur_ms / 1000;
    const ms = dur_ms % 1000;
    const hh = total_s / 3600;
    const mm = (total_s % 3600) / 60;
    const ss = total_s % 60;
    const content = try std.fmt.allocPrint(allocator, "WEBVTT\n\n00:00:00.000 --> {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}\n{s}\n", .{
        hh, mm, ss, ms, clean,
    });
    defer allocator.free(content);
    const f = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true });
    defer f.close(io);
    try f.writeStreamingAll(io, content);
    return content.len;
}

/// Format a SubRip (`.srt`) subtitle file (`00:00:00,000 --> HH:MM:SS,mmm`) for a voice cue.
fn writeSrtFile(allocator: std.mem.Allocator, io: std.Io, path: []const u8, dur_ms: u32, text: []const u8) !usize {
    const clean = try markup.stripMarkup(allocator, text);
    defer allocator.free(clean);
    const total_s = dur_ms / 1000;
    const ms = dur_ms % 1000;
    const hh = total_s / 3600;
    const mm = (total_s % 3600) / 60;
    const ss = total_s % 60;
    const content = try std.fmt.allocPrint(allocator, "1\n00:00:00,000 --> {d:0>2}:{d:0>2}:{d:0>2},{d:0>3}\n{s}\n\n", .{
        hh, mm, ss, ms, clean,
    });
    defer allocator.free(content);
    const f = try std.Io.Dir.cwd().createFile(io, path, .{ .truncate = true });
    defer f.close(io);
    try f.writeStreamingAll(io, content);
    return content.len;
}

fn appendJsonStr(out: *std.ArrayList(u8), allocator: std.mem.Allocator, s: []const u8) !void {
    try out.append(allocator, '"');
    for (s) |c| switch (c) {
        '"' => try out.appendSlice(allocator, "\\\""),
        '\\' => try out.appendSlice(allocator, "\\\\"),
        '\n' => try out.appendSlice(allocator, "\\n"),
        '\r' => try out.appendSlice(allocator, "\\r"),
        '\t' => try out.appendSlice(allocator, "\\t"),
        0x00...0x08, 0x0b, 0x0c, 0x0e...0x1f => {
            var esc: [6]u8 = undefined;
            try out.appendSlice(allocator, std.fmt.bufPrint(&esc, "\\u{x:0>4}", .{c}) catch unreachable);
        },
        else => try out.append(allocator, c),
    };
    try out.append(allocator, '"');
}

const CachedEntry = struct {
    sha256: []const u8,
    duration_ms: u32,
    lufs: f32,
    lip_sync: [16]u8 = @splat(0),
};

fn fileExistsNonEmpty(io: std.Io, path: []const u8) bool {
    const f = std.Io.Dir.cwd().openFile(io, path, .{}) catch return false;
    defer f.close(io);
    const st = f.stat(io) catch return false;
    return st.size > 0;
}

/// Run a complete incremental batch build, skipping unchanged cues via SHA-256 cache verification,
/// writing encoded voice assets and `manifest.json`.
pub fn runBatch(
    allocator: std.mem.Allocator,
    io: std.Io,
    engine: *const engine_mod.TtsEngine,
    manifest: *const BatchManifest,
    engine_override: voice_mod.EnginePreference,
) !BatchSummary {
    return runBatchWithOptions(allocator, io, engine, manifest, engine_override, false);
}

pub fn runBatchWithOptions(
    allocator: std.mem.Allocator,
    io: std.Io,
    engine: *const engine_mod.TtsEngine,
    manifest: *const BatchManifest,
    engine_override: voice_mod.EnginePreference,
    force_rebuild: bool,
) !BatchSummary {
    return runBatchParallel(allocator, io, engine, manifest, engine_override, force_rebuild, 2);
}

const EntryOutput = struct {
    cached: bool = false,
    generated: bool = false,
    bytes_written: usize = 0,
    duration_ms: u32 = 0,
    lufs: f32 = -16.0,
    locale_code: []const u8 = "en",
    short_hash: [16]u8 = @splat('0'),
    lip_sync: [16]u8 = @splat(0),
    safe_id: []u8 = &.{},
    err: ?anyerror = null,
};

/// Run a complete incremental batch build with bounded parallelism (`workers` clamped to `1..2`),
/// skipping unchanged cues via SHA-256 cache verification, writing audio + optional WebVTT + manifest.
pub fn runBatchParallel(
    allocator: std.mem.Allocator,
    io: std.Io,
    engine: *const engine_mod.TtsEngine,
    manifest: *const BatchManifest,
    engine_override: voice_mod.EnginePreference,
    force_rebuild: bool,
    requested_workers: usize,
) !BatchSummary {
    const cwd = std.Io.Dir.cwd();
    try cwd.createDirPath(io, manifest.out_dir);
    if (std.fs.path.dirname(manifest.manifest_out)) |mdir| {
        if (mdir.len > 0) try cwd.createDirPath(io, mdir);
    }

    // Load previous manifest.json if present for true incremental SHA-256 caching
    var prev_doc: ?std.json.Parsed(std.json.Value) = null;
    defer if (prev_doc) |*d| d.deinit();
    var prev_raw: ?[]u8 = null;
    defer if (prev_raw) |b| allocator.free(b);
    var prev_cache = std.StringHashMap(CachedEntry).init(allocator);
    defer prev_cache.deinit();

    if (!force_rebuild) {
        if (cwd.openFile(io, manifest.manifest_out, .{})) |pf| {
            const st = pf.stat(io) catch null;
            if (st) |s| {
                if (s.size > 0 and s.size <= 32 * 1024 * 1024) {
                    if (allocator.alloc(u8, @intCast(s.size))) |buf| {
                        const rn = pf.readPositionalAll(io, buf, 0) catch 0;
                        prev_raw = buf;
                        if (rn > 0) {
                            if (std.json.parseFromSlice(std.json.Value, allocator, buf[0..rn], .{})) |parsed| {
                                prev_doc = parsed;
                                if (parsed.value == .object) {
                                    if (parsed.value.object.get("cues")) |cv| {
                                        if (cv == .object) {
                                            var cit = cv.object.iterator();
                                            while (cit.next()) |kv| {
                                                if (kv.value_ptr.* != .object) continue;
                                                const co = kv.value_ptr.object;
                                                const sha_v = co.get("sha256") orelse continue;
                                                if (sha_v != .string) continue;
                                                const dur_ms: u32 = if (co.get("durationMs")) |dv| (if (dv == .integer and dv.integer >= 0) @intCast(dv.integer) else 0) else 0;
                                                const lufs: f32 = if (co.get("lufs")) |lv| switch (lv) {
                                                    .float => |fl| @floatCast(fl),
                                                    .integer => |ii| @floatFromInt(ii),
                                                    else => -16.0,
                                                } else -16.0;
                                                var lip: [16]u8 = @splat(0);
                                                if (co.get("lipSync")) |lsv| {
                                                    if (lsv == .array) {
                                                        for (0..@min(16, lsv.array.items.len)) |bi| {
                                                            if (lsv.array.items[bi] == .integer) {
                                                                lip[bi] = @intCast(std.math.clamp(lsv.array.items[bi].integer, 0, 100));
                                                            }
                                                        }
                                                    }
                                                }
                                                prev_cache.put(kv.key_ptr.*, .{
                                                    .sha256 = sha_v.string,
                                                    .duration_ms = dur_ms,
                                                    .lufs = lufs,
                                                    .lip_sync = lip,
                                                }) catch {};
                                            }
                                        }
                                    }
                                }
                            } else |_| {}
                        }
                    } else |_| {}
                }
            }
            pf.close(io);
        } else |_| {}
    }

    const results = try allocator.alloc(EntryOutput, manifest.entries.len);
    defer {
        for (results) |r| {
            if (r.safe_id.len > 0) allocator.free(r.safe_id);
        }
        allocator.free(results);
    }
    @memset(results, .{});

    const WorkerCtx = struct {
        allocator: std.mem.Allocator,
        io: std.Io,
        engine: *const engine_mod.TtsEngine,
        manifest: *const BatchManifest,
        engine_override: voice_mod.EnginePreference,
        prev_cache: *const std.StringHashMap(CachedEntry),
        results: []EntryOutput,
        next_idx: std.atomic.Value(usize),

        fn run(self: *@This()) void {
            const local_cwd = std.Io.Dir.cwd();
            while (true) {
                const idx = self.next_idx.fetchAdd(1, .monotonic);
                if (idx >= self.manifest.entries.len) break;
                const entry = self.manifest.entries[idx];
                self.processOne(local_cwd, idx, entry) catch |err| {
                    self.results[idx].err = err;
                };
            }
        }

        fn processOne(self: *@This(), local_cwd: std.Io.Dir, idx: usize, entry: BatchEntry) !void {
            const a = self.allocator;
            var voice = self.engine.loadPresetVoice(entry.voice) catch blk: {
                const f = try local_cwd.openFile(self.io, entry.voice, .{});
                defer f.close(self.io);
                const st = try f.stat(self.io);
                if (st.size == 0 or st.size > pack.max_pack_bytes) return error.InvalidVoice;
                const raw = try a.alloc(u8, @intCast(st.size));
                defer a.free(raw);
                const n = try f.readPositionalAll(self.io, raw, 0);
                break :blk try self.engine.loadVoiceBytes(raw[0..n]);
            };
            defer voice.deinit(a);

            const vjson = try pack.writeVoiceJson(a, &voice);
            defer a.free(vjson);
            const hash_hex = entryCacheHex(entry, vjson, self.manifest.sample_rate);
            const short_hash = hash_hex[0..16];
            const safe_id = try sanitizeFileId(a, entry.id);

            self.results[idx].safe_id = safe_id;
            self.results[idx].short_hash = short_hash.*;
            self.results[idx].locale_code = (entry.locale orelse voice.locale).code();

            // Check incremental cache hit
            if (self.prev_cache.get(entry.id)) |ce| {
                if (std.mem.eql(u8, ce.sha256, short_hash)) {
                    var all_present = true;
                    for (self.manifest.formats) |fmt| {
                        const rel_name = try std.fmt.allocPrint(a, "{s}.{s}", .{ safe_id, formatFileSuffix(fmt, self.manifest.formats) });
                        defer a.free(rel_name);
                        const full_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, rel_name });
                        defer a.free(full_path);
                        if (!fileExistsNonEmpty(self.io, full_path)) {
                            all_present = false;
                            break;
                        }
                    }
                    if (all_present and self.manifest.emit_vtt) {
                        const vtt_rel = try std.fmt.allocPrint(a, "{s}.vtt", .{safe_id});
                        defer a.free(vtt_rel);
                        const vtt_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, vtt_rel });
                        defer a.free(vtt_path);
                        if (!fileExistsNonEmpty(self.io, vtt_path)) all_present = false;
                    }
                    if (all_present and self.manifest.emit_srt) {
                        const srt_rel = try std.fmt.allocPrint(a, "{s}.srt", .{safe_id});
                        defer a.free(srt_rel);
                        const srt_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, srt_rel });
                        defer a.free(srt_path);
                        if (!fileExistsNonEmpty(self.io, srt_path)) all_present = false;
                    }
                    if (all_present) {
                        self.results[idx].cached = true;
                        self.results[idx].duration_ms = ce.duration_ms;
                        self.results[idx].lufs = ce.lufs;
                        self.results[idx].lip_sync = ce.lip_sync;
                        return;
                    }
                }
            }

            var res = try self.engine.synthesize(&voice, entry.text, .{
                .engine = self.engine_override,
                .locale = entry.locale,
                .style = entry.style,
                .speed = entry.speed,
                .pitch_semitones = entry.pitch_semitones,
                .seed = entry.seed,
                .sample_rate = self.manifest.sample_rate,
            });
            defer res.deinit(a);

            const dur_ms: u32 = @intFromFloat(@as(f64, @floatFromInt(res.samples.len)) * 1000.0 / @as(f64, @floatFromInt(@max(res.sample_rate, 1))));
            self.results[idx].generated = true;
            self.results[idx].duration_ms = dur_ms;
            self.results[idx].lufs = res.lufs;
            self.results[idx].lip_sync = computeLipSyncEnvelope(res.samples);

            var written: usize = 0;
            for (self.manifest.formats) |fmt| {
                const encoded = try res.encode(a, fmt);
                defer a.free(encoded);
                const rel_name = try std.fmt.allocPrint(a, "{s}.{s}", .{ safe_id, formatFileSuffix(fmt, self.manifest.formats) });
                defer a.free(rel_name);
                const full_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, rel_name });
                defer a.free(full_path);

                const out_file = try local_cwd.createFile(self.io, full_path, .{ .truncate = true });
                defer out_file.close(self.io);
                try out_file.writeStreamingAll(self.io, encoded);
                written += encoded.len;
            }
            if (self.manifest.emit_vtt) {
                const vtt_rel = try std.fmt.allocPrint(a, "{s}.vtt", .{safe_id});
                defer a.free(vtt_rel);
                const vtt_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, vtt_rel });
                defer a.free(vtt_path);
                written += try writeWebVttFile(a, self.io, vtt_path, dur_ms, entry.text);
            }
            if (self.manifest.emit_srt) {
                const srt_rel = try std.fmt.allocPrint(a, "{s}.srt", .{safe_id});
                defer a.free(srt_rel);
                const srt_path = try std.fs.path.join(a, &.{ self.manifest.out_dir, srt_rel });
                defer a.free(srt_path);
                written += try writeSrtFile(a, self.io, srt_path, dur_ms, entry.text);
            }
            self.results[idx].bytes_written = written;
        }
    };

    var wctx = WorkerCtx{
        .allocator = allocator,
        .io = io,
        .engine = engine,
        .manifest = manifest,
        .engine_override = engine_override,
        .prev_cache = &prev_cache,
        .results = results,
        .next_idx = std.atomic.Value(usize).init(0),
    };

    // Bounded parallelism: at most 2 workers (1 spawned + main thread) to stay memory-safe on 18 GB hosts
    const n_workers = @max(1, @min(requested_workers, @min(@as(usize, 2), manifest.entries.len)));
    if (n_workers == 2) {
        if (std.Thread.spawn(.{}, WorkerCtx.run, .{&wctx})) |th| {
            wctx.run();
            th.join();
        } else |_| {
            wctx.run();
        }
    } else {
        wctx.run();
    }

    var summary = BatchSummary{ .total = manifest.entries.len };
    var out_json: std.ArrayList(u8) = .empty;
    defer out_json.deinit(allocator);
    try out_json.appendSlice(allocator, "{\n  \"schema\": \"zig-tts/cue-manifest/v1\",\n  \"cues\": {\n");

    var num_buf: [128]u8 = undefined;
    for (manifest.entries, 0..) |entry, idx| {
        const r = results[idx];
        if (r.err) |e| return e;
        if (r.cached) summary.cached += 1;
        if (r.generated) summary.generated += 1;
        summary.bytes_written += r.bytes_written;
        summary.total_duration_ms += r.duration_ms;

        if (idx > 0) try out_json.appendSlice(allocator, ",\n");
        try out_json.appendSlice(allocator, "    ");
        try appendJsonStr(&out_json, allocator, entry.id);
        try out_json.appendSlice(allocator, ": {\"voice\":");
        try appendJsonStr(&out_json, allocator, entry.voice);
        try out_json.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, ",\"locale\":\"{s}\",\"durationMs\":{d},\"lufs\":{d:.1},\"sha256\":\"{s}\",\"lipSync\":[", .{
            r.locale_code,
            r.duration_ms,
            r.lufs,
            r.short_hash,
        }));
        for (r.lip_sync, 0..) |lv, bi| {
            if (bi > 0) try out_json.append(allocator, ',');
            try out_json.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "{d}", .{lv}));
        }
        try out_json.appendSlice(allocator, "],\"files\":{");
        for (manifest.formats, 0..) |fmt, fi| {
            const rel_name = try std.fmt.allocPrint(allocator, "{s}.{s}", .{ r.safe_id, formatFileSuffix(fmt, manifest.formats) });
            defer allocator.free(rel_name);
            if (fi > 0) try out_json.append(allocator, ',');
            try appendJsonStr(&out_json, allocator, @tagName(fmt));
            try out_json.append(allocator, ':');
            try appendJsonStr(&out_json, allocator, rel_name);
        }
        if (manifest.emit_vtt) {
            const vtt_rel = try std.fmt.allocPrint(allocator, "{s}.vtt", .{r.safe_id});
            defer allocator.free(vtt_rel);
            try out_json.appendSlice(allocator, ",\"vtt\":");
            try appendJsonStr(&out_json, allocator, vtt_rel);
        }
        if (manifest.emit_srt) {
            const srt_rel = try std.fmt.allocPrint(allocator, "{s}.srt", .{r.safe_id});
            defer allocator.free(srt_rel);
            try out_json.appendSlice(allocator, ",\"srt\":");
            try appendJsonStr(&out_json, allocator, srt_rel);
        }
        try out_json.appendSlice(allocator, "}}");
    }

    try out_json.appendSlice(allocator, "\n  }\n}\n");
    const mf = try cwd.createFile(io, manifest.manifest_out, .{ .truncate = true });
    defer mf.close(io);
    try mf.writeStreamingAll(io, out_json.items);

    return summary;
}

test "parseManifest and cache key derivation are deterministic" {
    const a = std.testing.allocator;
    const raw =
        \\{"sample_rate":24000,"formats":["flac","wav"],"out_dir":"out","manifest_out":"out/m.json",
        \\ "entries":[{"id":"alert.en.victory","voice":"settlers.alert_en","locale":"en","text":"Victory!"}]}
    ;
    var m = try parseManifest(a, raw);
    defer m.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), m.entries.len);
    const h1 = entryCacheHex(m.entries[0], "{}", 24000);
    const h2 = entryCacheHex(m.entries[0], "{}", 24000);
    try std.testing.expectEqualStrings(&h1, &h2);

    // Format suffix disambiguation prevents wav_s16 & wav_adpcm clobbering each other
    const dual = [_]master.OutputFormat{ .wav_s16, .wav_adpcm, .wav_f32 };
    try std.testing.expectEqualStrings("wav", formatFileSuffix(.wav_s16, &dual));
    try std.testing.expectEqualStrings("adpcm.wav", formatFileSuffix(.wav_adpcm, &dual));
    try std.testing.expectEqualStrings("f32.wav", formatFileSuffix(.wav_f32, &dual));

    const safe = try sanitizeFileId(a, "../evil..cue");
    defer a.free(safe);
    try std.testing.expect(std.mem.indexOf(u8, safe, "..") == null);
    try std.testing.expect(safe[0] != '.');
}
