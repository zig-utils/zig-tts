//! `tts` CLI:
//!   tts speak  <text> [--voice <id|file>] [-o <out.wav|flac>] [--format wav|flac|adpcm|pcm] [--locale en|de|fr] [--style <name>] [--speed <f>] [--pitch <st>] [--engine auto|kokoro|vits|formant] [--play]
//!   tts voice  [list | inspect <id|file> | blend --from <id:w> ... -o <out.zvoice> | clone --ref <in.wav> --name <n> -o <out.zvoice> | pack <in.voice.json> -o <out.zvoice>]
//!   tts batch  <manifest.json> [--engine auto|kokoro|vits|formant]
//!   tts studio [--host 127.0.0.1] [--port 8765]
//!   tts serve  [--host 127.0.0.1] [--port 8080]
//!   tts models [list | quantize <in.safetensors> -o <out.gguf>]
//!   tts version
const std = @import("std");
const tts = @import("tts");
const audio = @import("audio");
const server_mod = @import("server/Server.zig");

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    var out_buf: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const out = &stdout.interface;

    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 2 or std.mem.eql(u8, args[1], "-h") or std.mem.eql(u8, args[1], "--help")) {
        try printHelp(out);
        try out.flush();
        return;
    }

    const cmd = args[1];
    if (std.mem.eql(u8, cmd, "version") or std.mem.eql(u8, cmd, "--version")) {
        try out.print("zig-tts {f} (cpu={s}, accelerate={}, metal={})\n", .{
            tts.version,
            @tagName(tts.cpu.detect()),
            tts.use_accelerate,
            tts.use_metal,
        });
        try out.flush();
        return;
    }

    if (std.mem.eql(u8, cmd, "speak")) {
        try cmdSpeak(gpa, io, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "phonemize") or std.mem.eql(u8, cmd, "g2p")) {
        try cmdPhonemize(gpa, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "voice") or std.mem.eql(u8, cmd, "voices")) {
        try cmdVoice(gpa, io, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "batch")) {
        try cmdBatch(gpa, io, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "dialogue") or std.mem.eql(u8, cmd, "scene")) {
        try cmdDialogue(gpa, io, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "studio")) {
        try cmdServe(gpa, io, out, args[2..], true, 8765);
    } else if (std.mem.eql(u8, cmd, "serve")) {
        try cmdServe(gpa, io, out, args[2..], false, 8080);
    } else if (std.mem.eql(u8, cmd, "models")) {
        try cmdModels(gpa, io, init.environ_map, out, args[2..]);
    } else if (std.mem.eql(u8, cmd, "analyze")) {
        try cmdAnalyze(gpa, io, out, args[2..]);
    } else {
        try out.print("Unknown command: {s}\n", .{cmd});
        try printHelp(out);
    }
    try out.flush();
}

fn printHelp(out: *std.Io.Writer) !void {
    try out.writeAll(
        \\zig-tts — Pure-Zig Voice Creation & Hybrid TTS Engine
        \\
        \\Commands:
        \\  tts speak <text|--stdin> [opts]        Synthesize speech to WAV/FLAC/AIFF/ADPCM/PCM or --play
        \\      --voice/-v <id|file>  -o <out>  --format/-f wav|wav_f32|flac|aiff|adpcm|pcm|pcm_f32
        \\      --locale en|de|fr  --style <name>  --speed <f>  --pitch <st>  --pause-scale <f>
        \\      --sample-rate/-r <Hz>  --seed <n>  --engine auto|kokoro|vits|formant
        \\      --no-fx  --strict-markup  --stats  --play
        \\  tts phonemize <text> [opts]            Print pure-Zig IPA transcription (--locale en|de|fr --strict-markup --json)
        \\  tts analyze <audio-file> [--json]      Inspect WAV/FLAC/OGG/AIFF audio quality (duration, RMS, peak, clipping, silence)
        \\  tts voice list [--pack <p>] [-q <q>] [--json] List all 30 built-in voices (18 default + 12 Settlers III)
        \\  tts voice aliases [--json]             List OpenAI voice aliases -> built-in preset mappings
        \\  tts voice similar <id> [--limit N] [--json] Rank nearest built-in voices by style cosine similarity
        \\  tts voice audition <id|file> [--play]  Synthesize a quick sample line for a voice
        \\  tts voice inspect <id|file> [--summary] Print voice JSON recipe or compact summary
        \\  tts voice diff <voiceA> <voiceB>       Compare two voices (prosody, traits, FX, style cosine similarity)
        \\  tts voice validate <file>              Validate a .voice.json recipe or SHA-256 .zvoice pack
        \\  tts voice blend --from id:w... [opts]  Create a custom SLERP-blended .zvoice pack
        \\      --name <n> -o <out.zvoice> --pitch <st> --rate <f> --formant-shift <f>
        \\      --age/--depth/--warmth/--rasp/--breathiness <f> --reverb <preset> --divine --locale en|de|fr
        \\  tts voice clone --ref in.wav [opts]    Clone a custom .zvoice from a WAV/FLAC/OGG/AIFF recording
        \\  tts voice pack <in.json> -o <out>      Pack a .voice.json recipe into binary .zvoice
        \\  tts batch <manifest.json> [opts]       Compile a game voice pack incrementally (SHA-256 cached)
        \\      --force  --vtt  --srt  --workers 1|2  --engine auto|kokoro|vits|formant
        \\  tts dialogue <script.json> [opts]      Render a stereo multi-speaker dialogue scene
        \\      -o scene.wav  --format wav|flac|adpcm|pcm  --vtt scene.vtt  --srt scene.srt
        \\  tts studio [--host 127.0.0.1] [--port 8765] Launch the local Voice Designer Studio web UI
        \\  tts serve  [--host 127.0.0.1] [--port 8080] Start the OpenAI-compatible HTTP TTS server
        \\  tts models list [--json]               Show neural & built-in model catalog
        \\  tts models get <alias> [--cache dir]   Download a neural model into the local cache
        \\  tts models verify <file> [--sha256 h]  Compute or verify SHA-256 checksum of a cached model
        \\  tts models quantize <in> -o <out.gguf> Quantize .safetensors to Q8_0 GGUF
        \\  tts version                            Print version & backend capabilities
        \\
    );
}

fn readFileAll(allocator: std.mem.Allocator, io: std.Io, path: []const u8) ![]u8 {
    const f = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer f.close(io);
    const st = try f.stat(io);
    const buf = try allocator.alloc(u8, @intCast(st.size));
    errdefer allocator.free(buf);
    const n = try f.readPositionalAll(io, buf, 0);
    return buf[0..n];
}

fn writeFileAll(io: std.Io, path: []const u8, bytes: []const u8) !void {
    if (std.fs.path.dirname(path)) |dir| {
        if (dir.len > 0) std.Io.Dir.cwd().createDirPath(io, dir) catch {};
    }
    const f = try std.Io.Dir.cwd().createFile(io, path, .{});
    defer f.close(io);
    try f.writeStreamingAll(io, bytes);
}

fn loadVoiceAuto(allocator: std.mem.Allocator, io: std.Io, engine: *const tts.TtsEngine, id_or_path: []const u8) !tts.Voice {
    return engine.loadPresetVoice(id_or_path) catch {
        const raw = try readFileAll(allocator, io, id_or_path);
        defer allocator.free(raw);
        return engine.loadVoiceBytes(raw);
    };
}

fn cmdSpeak(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8) !void {
    var text: ?[]const u8 = null;
    var voice_id: []const u8 = "narrator";
    var out_path: []const u8 = "speech.wav";
    var fmt_str: ?[]const u8 = null;
    var vtt_path: ?[]const u8 = null;
    var srt_path: ?[]const u8 = null;
    var locale_opt: ?tts.Locale = null;
    var style_opt: ?[]const u8 = null;
    var speed: f32 = 0.0;
    var pitch: f32 = 0.0;
    var sample_rate: u32 = 0;
    var pause_scale_opt: ?f32 = null;
    var seed: u64 = 1;
    var apply_fx: bool = true;
    var strict_markup: bool = false;
    var show_stats: bool = false;
    var eng_pref: tts.voice.Voice.EnginePreference = .auto;
    var lexicon_path: ?[]const u8 = null;
    var kokoro_path: ?[]const u8 = null;
    var vits_path: ?[]const u8 = null;
    var play_audio: bool = false;
    var stdin_buf: std.ArrayList(u8) = .empty;
    defer stdin_buf.deinit(gpa);

    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        const a = args[i];
        if ((std.mem.eql(u8, a, "--voice") or std.mem.eql(u8, a, "-v")) and i + 1 < args.len) {
            i += 1;
            voice_id = args[i];
        } else if ((std.mem.eql(u8, a, "--output") or std.mem.eql(u8, a, "-o")) and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if ((std.mem.eql(u8, a, "--format") or std.mem.eql(u8, a, "-f")) and i + 1 < args.len) {
            i += 1;
            fmt_str = args[i];
        } else if (std.mem.eql(u8, a, "--vtt") and i + 1 < args.len) {
            i += 1;
            vtt_path = args[i];
        } else if (std.mem.eql(u8, a, "--srt") and i + 1 < args.len) {
            i += 1;
            srt_path = args[i];
        } else if (std.mem.eql(u8, a, "--locale") and i + 1 < args.len) {
            i += 1;
            locale_opt = tts.Locale.parse(args[i]);
        } else if (std.mem.eql(u8, a, "--style") and i + 1 < args.len) {
            i += 1;
            style_opt = args[i];
        } else if (std.mem.eql(u8, a, "--speed") and i + 1 < args.len) {
            i += 1;
            speed = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, a, "--pitch") and i + 1 < args.len) {
            i += 1;
            pitch = try std.fmt.parseFloat(f32, args[i]);
        } else if (std.mem.eql(u8, a, "--pause-scale") and i + 1 < args.len) {
            i += 1;
            pause_scale_opt = try std.fmt.parseFloat(f32, args[i]);
        } else if ((std.mem.eql(u8, a, "--sample-rate") or std.mem.eql(u8, a, "-r")) and i + 1 < args.len) {
            i += 1;
            sample_rate = try std.fmt.parseInt(u32, args[i], 10);
        } else if (std.mem.eql(u8, a, "--seed") and i + 1 < args.len) {
            i += 1;
            seed = try std.fmt.parseInt(u64, args[i], 10);
        } else if (std.mem.eql(u8, a, "--engine") and i + 1 < args.len) {
            i += 1;
            eng_pref = tts.voice.Voice.EnginePreference.parse(args[i]);
        } else if (std.mem.eql(u8, a, "--lexicon") and i + 1 < args.len) {
            i += 1;
            lexicon_path = args[i];
        } else if (std.mem.eql(u8, a, "--kokoro") and i + 1 < args.len) {
            i += 1;
            kokoro_path = args[i];
        } else if (std.mem.eql(u8, a, "--vits") and i + 1 < args.len) {
            i += 1;
            vits_path = args[i];
        } else if (std.mem.eql(u8, a, "--no-fx")) {
            apply_fx = false;
        } else if (std.mem.eql(u8, a, "--strict-markup")) {
            strict_markup = true;
        } else if (std.mem.eql(u8, a, "--stats")) {
            show_stats = true;
        } else if (std.mem.eql(u8, a, "--play")) {
            play_audio = true;
        } else if (std.mem.eql(u8, a, "--stdin") or std.mem.eql(u8, a, "-")) {
            stdin_buf.clearRetainingCapacity();
            var tmp: [4096]u8 = undefined;
            const stdin_file = std.Io.File.stdin();
            while (true) {
                const rn = stdin_file.readStreaming(io, &.{&tmp}) catch 0;
                if (rn == 0) break;
                try stdin_buf.appendSlice(gpa, tmp[0..rn]);
                if (stdin_buf.items.len > 256 * 1024) break;
            }
            text = std.mem.trim(u8, stdin_buf.items, " \t\r\n");
        } else if (text == null and a.len > 0 and a[0] != '-') {
            text = a;
        }
    }

    const input_text = text orelse return error.MissingText;
    const fmt = if (fmt_str) |fs| try tts.OutputFormat.parse(fs) else if (std.mem.endsWith(u8, out_path, ".flac")) tts.OutputFormat.flac else if (std.mem.endsWith(u8, out_path, ".aiff") or std.mem.endsWith(u8, out_path, ".aif")) tts.OutputFormat.aiff else if (std.mem.endsWith(u8, out_path, ".pcm")) tts.OutputFormat.pcm_s16 else tts.OutputFormat.wav_s16;

    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();
    if (lexicon_path) |lp| {
        const lbytes = try readFileAll(gpa, io, lp);
        defer gpa.free(lbytes);
        try engine.loadLexiconJson(lbytes, locale_opt orelse .en);
    }
    if (kokoro_path) |kp| {
        const kbytes = try readFileAll(gpa, io, kp);
        defer gpa.free(kbytes);
        try engine.loadKokoroBytes(kbytes);
    }
    if (vits_path) |vp| {
        const vbytes = try readFileAll(gpa, io, vp);
        defer gpa.free(vbytes);
        try engine.loadVitsBytes(vbytes);
    }
    var v = try loadVoiceAuto(gpa, io, &engine, voice_id);
    defer v.deinit(gpa);
    if (pause_scale_opt) |ps| v.prosody.pause_scale = std.math.clamp(ps, 0.25, 4.0);

    var res = try engine.synthesize(&v, input_text, .{
        .engine = eng_pref,
        .locale = locale_opt,
        .style = style_opt,
        .speed = speed,
        .pitch_semitones = pitch,
        .sample_rate = sample_rate,
        .seed = seed,
        .apply_fx = apply_fx,
        .strict_markup = strict_markup,
    });
    defer res.deinit(gpa);

    const encoded = try res.encode(gpa, fmt);
    defer gpa.free(encoded);
    try writeFileAll(io, out_path, encoded);

    const dur_ms: u32 = @intFromFloat(@as(f64, @floatFromInt(res.samples.len)) * 1000.0 / @as(f64, @floatFromInt(@max(res.sample_rate, 1))));
    if (vtt_path != null or srt_path != null) {
        const clean = try tts.g2p.markup.stripMarkup(gpa, input_text);
        defer gpa.free(clean);
        const total_s = dur_ms / 1000;
        const ms = dur_ms % 1000;
        const hh = total_s / 3600;
        const mm = (total_s % 3600) / 60;
        const ss = total_s % 60;
        if (vtt_path) |vp| {
            const vtt = try std.fmt.allocPrint(gpa, "WEBVTT\n\n00:00:00.000 --> {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3}\n{s}\n", .{ hh, mm, ss, ms, clean });
            defer gpa.free(vtt);
            try writeFileAll(io, vp, vtt);
        }
        if (srt_path) |sp| {
            const srt = try std.fmt.allocPrint(gpa, "1\n00:00:00,000 --> {d:0>2}:{d:0>2}:{d:0>2},{d:0>3}\n{s}\n\n", .{ hh, mm, ss, ms, clean });
            defer gpa.free(srt);
            try writeFileAll(io, sp, srt);
        }
    }

    const dur_s = @as(f64, @floatFromInt(res.samples.len)) / @as(f64, @floatFromInt(res.sample_rate));
    try out.print("wrote {s} ({d} bytes, {d:.2}s, {d} Hz, {d:.1} LUFS, peak={d:.1} dBFS, rtf={d:.3}, engine={s})\nipa: /{s}/\n", .{
        out_path,
        encoded.len,
        dur_s,
        res.sample_rate,
        res.lufs,
        res.true_peak_db,
        res.rtf,
        @tagName(res.engine_used),
        res.ipa,
    });
    if (show_stats) {
        const st = tts.fx.master.analyzePcm(res.samples, res.sample_rate);
        try out.print("stats: rms={d:.1} dBFS, peak={d:.1} dBFS, clipped={d}, silence={d:.1}%\n", .{
            st.rms_db,
            st.peak_db,
            st.clipped_samples,
            st.silence_ratio * 100.0,
        });
    }

    if (play_audio) {
        const builtin = @import("builtin");
        const player_cmd: ?[]const u8 = switch (builtin.os.tag) {
            .macos => "afplay",
            .linux => "aplay",
            else => null,
        };
        if (player_cmd) |pcmd| {
            var child = std.process.spawn(io, .{ .argv = &.{ pcmd, out_path } }) catch return;
            _ = child.wait(io) catch {};
        }
    }
}

fn cmdVoice(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8) !void {
    const sub: []const u8 = if (args.len > 0) args[0] else "list";
    if (std.mem.eql(u8, sub, "similar") and args.len >= 2) {
        var limit: usize = 5;
        var as_json = false;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--limit") and i + 1 < args.len) {
                i += 1;
                limit = @max(1, @min(30, try std.fmt.parseInt(usize, args[i], 10)));
            } else if (std.mem.eql(u8, args[i], "--json")) {
                as_json = true;
            }
        }
        var engine = try tts.TtsEngine.init(gpa, .{});
        defer engine.deinit();
        var src_v = try loadVoiceAuto(gpa, io, &engine, args[1]);
        defer src_v.deinit(gpa);
        const src_style = src_v.styleForLength(0) orelse return error.InvalidVoice;

        const Ranked = struct { id: []const u8, name: []const u8, sim: f32 };
        var ranked: [tts.voice.presets.builtin_presets.len]Ranked = undefined;
        var count: usize = 0;
        for (tts.voice.presets.builtin_presets) |p| {
            if (std.ascii.eqlIgnoreCase(p.id, src_v.id)) continue;
            var cand = engine.loadPresetVoice(p.id) catch continue;
            defer cand.deinit(gpa);
            const cs = cand.styleForLength(0) orelse continue;
            ranked[count] = .{ .id = p.id, .name = p.name, .sim = tts.voice.blend.cosineSimilarity(src_style, cs) };
            count += 1;
        }
        std.mem.sort(Ranked, ranked[0..count], {}, struct {
            fn gt(_: void, a: Ranked, b: Ranked) bool {
                return a.sim > b.sim;
            }
        }.gt);
        const n = @min(limit, count);
        if (as_json) {
            try out.writeByte('[');
            for (ranked[0..n], 0..) |r, idx| {
                if (idx > 0) try out.writeByte(',');
                try out.print("{{\"id\":\"{s}\",\"name\":\"{s}\",\"cosine_similarity\":{d:.4}}}", .{ r.id, r.name, r.sim });
            }
            try out.writeAll("]\n");
        } else {
            for (ranked[0..n]) |r| {
                try out.print("{s:<24} {d:>6.1}%  {s}\n", .{ r.id, r.sim * 100.0, r.name });
            }
        }
        return;
    }
    if (std.mem.eql(u8, sub, "aliases")) {
        var as_json = false;
        for (args[1..]) |a| {
            if (std.mem.eql(u8, a, "--json")) as_json = true;
        }
        if (as_json) {
            try out.writeByte('{');
            for (tts.voice.presets.openai_aliases, 0..) |al, idx| {
                if (idx > 0) try out.writeByte(',');
                try out.print("\"{s}\":\"{s}\"", .{ al.alias, al.target_id });
            }
            try out.writeAll("}\n");
        } else {
            for (tts.voice.presets.openai_aliases) |al| {
                try out.print("{s:<14} -> {s}\n", .{ al.alias, al.target_id });
            }
        }
        return;
    }

    if (std.mem.eql(u8, sub, "list")) {
        var pack_filter: ?[]const u8 = null;
        var query_filter: ?[]const u8 = null;
        var as_json = false;
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--pack") and i + 1 < args.len) {
                i += 1;
                pack_filter = args[i];
            } else if ((std.mem.eql(u8, args[i], "--filter") or std.mem.eql(u8, args[i], "-q")) and i + 1 < args.len) {
                i += 1;
                query_filter = args[i];
            } else if (std.mem.eql(u8, args[i], "--json")) {
                as_json = true;
            }
        }
        var shown: usize = 0;
        if (as_json) try out.writeByte('[');
        for (tts.voice.presets.builtin_presets) |p| {
            if (pack_filter) |pf| {
                if (!containsIgnoreCase(p.pack_name, pf)) continue;
            }
            if (query_filter) |qf| {
                if (!containsIgnoreCase(p.id, qf) and !containsIgnoreCase(p.json, qf)) continue;
            }
            if (as_json) {
                if (shown > 0) try out.writeByte(',');
                try out.writeAll(p.json);
            } else {
                try out.print("{s:<22} [{s}]\n", .{ p.id, p.pack_name });
            }
            shown += 1;
        }
        if (as_json) {
            try out.writeAll("]\n");
        } else if (shown == 0) {
            try out.print("(no matching voices)\n", .{});
        }
        return;
    }

    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();

    if (std.mem.eql(u8, sub, "audition") and args.len >= 2) {
        const vid = args[1];
        var out_path: []const u8 = "audition.wav";
        var play_audio = false;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
                i += 1;
                out_path = args[i];
            } else if (std.mem.eql(u8, args[i], "--play")) {
                play_audio = true;
            }
        }
        var v = try loadVoiceAuto(gpa, io, &engine, vid);
        defer v.deinit(gpa);
        const line: []const u8 = switch (v.locale) {
            .de => "Willkommen! Euer Gebiet und Eure Siedlung stehen bereit.",
            .fr => "Bienvenue! Votre territoire et votre colonie sont prêts.",
            .en => "Greetings, Commander! Raise the banners and let our voices carry across the realm.",
        };
        var res = try engine.synthesize(&v, line, .{});
        defer res.deinit(gpa);
        const aud_fmt: tts.OutputFormat = if (std.mem.endsWith(u8, out_path, ".flac"))
            .flac
        else if (std.mem.endsWith(u8, out_path, ".aiff") or std.mem.endsWith(u8, out_path, ".aif"))
            .aiff
        else if (std.mem.endsWith(u8, out_path, ".pcm"))
            .pcm_s16
        else
            .wav_s16;
        const wav = try res.encode(gpa, aud_fmt);
        defer gpa.free(wav);
        try writeFileAll(io, out_path, wav);
        try out.print("auditioned {s} ({s}) -> {s} ({d} bytes, {d:.1} LUFS)\n", .{ v.name, v.id, out_path, wav.len, res.lufs });
        if (play_audio) {
            const builtin = @import("builtin");
            const pcmd: ?[]const u8 = switch (builtin.os.tag) {
                .macos => "afplay",
                .linux => "aplay",
                else => null,
            };
            if (pcmd) |pc| {
                var child = std.process.spawn(io, .{ .argv = &.{ pc, out_path } }) catch return;
                _ = child.wait(io) catch {};
            }
        }
        return;
    }

    if (std.mem.eql(u8, sub, "inspect") and args.len >= 2) {
        var summary = false;
        for (args[2..]) |a| {
            if (std.mem.eql(u8, a, "--summary") or std.mem.eql(u8, a, "-s")) summary = true;
        }
        var v = try loadVoiceAuto(gpa, io, &engine, args[1]);
        defer v.deinit(gpa);
        if (summary) {
            var norm_sq: f64 = 0.0;
            for (v.style_vector) |x| norm_sq += @as(f64, x) * @as(f64, x);
            try out.print(
                "id:            {s}\nname:          {s}\nlocale:        {s}\nengine:        {s}\nbase_f0_hz:    {d:.1}\nrate / pitch:  {d:.2}x / {d:.1} st (formant {d:.2})\nreverb / lufs: {s} (wet {d:.2}) / {d:.1} LUFS\ndivine_layer:  {}\nstyle_vector:  {d} row(s), {d} floats, L2={d:.3}\nstyles:        {d} named delivery preset(s)\n",
                .{
                    v.id,
                    v.name,
                    v.locale.code(),
                    @tagName(v.engine),
                    v.formant.base_f0_hz,
                    v.prosody.speaking_rate,
                    v.prosody.pitch_semitones,
                    v.prosody.formant_shift,
                    @tagName(v.fx.reverb_preset),
                    v.fx.reverb_wet,
                    v.fx.loudness_lufs,
                    v.fx.divine_enabled,
                    v.style_rows,
                    v.style_vector.len,
                    @sqrt(norm_sq),
                    v.styles.len,
                },
            );
            if (v.styles.len > 0) {
                try out.writeAll("style_names:   ");
                for (v.styles, 0..) |st, si| {
                    if (si > 0) try out.writeAll(", ");
                    try out.writeAll(st.name);
                }
                try out.writeByte('\n');
            }
            return;
        }
        const json = try tts.voice.pack.writeVoiceJson(gpa, &v);
        defer gpa.free(json);
        try out.writeAll(json);
        return;
    }

    if (std.mem.eql(u8, sub, "validate") and args.len >= 2) {
        const raw = try readFileAll(gpa, io, args[1]);
        defer gpa.free(raw);
        var v = try engine.loadVoiceBytes(raw);
        defer v.deinit(gpa);
        const kind: []const u8 = if (tts.voice.pack.isZvoice(raw)) "zvoice (SHA-256 verified)" else "voice.json";
        try out.print("valid {s}: id={s}, name={s}, locale={s}, style_rows={d}, vits_embed={d}, styles={d}\n", .{
            kind,
            v.id,
            v.name,
            v.locale.code(),
            v.style_rows,
            v.vits_embed.len,
            v.styles.len,
        });
        return;
    }

    if (std.mem.eql(u8, sub, "diff") and args.len >= 3) {
        var va = try loadVoiceAuto(gpa, io, &engine, args[1]);
        defer va.deinit(gpa);
        var vb = try loadVoiceAuto(gpa, io, &engine, args[2]);
        defer vb.deinit(gpa);
        const sim: f32 = if (va.styleForLength(0)) |sa| (if (vb.styleForLength(0)) |sb| tts.voice.blend.cosineSimilarity(sa, sb) else 0.0) else 0.0;
        try out.print(
            "Voice Diff: {s} vs {s}\n" ++
                "  locale:        {s:<14} | {s}\n" ++
                "  base_f0_hz:    {d:<14.1} | {d:.1}\n" ++
                "  speaking_rate: {d:<14.2} | {d:.2}\n" ++
                "  pitch_st:      {d:<14.2} | {d:.2}\n" ++
                "  formant_shift: {d:<14.2} | {d:.2}\n" ++
                "  depth/warmth:  {d:.2}/{d:<9.2} | {d:.2}/{d:.2}\n" ++
                "  rasp/breath:   {d:.2}/{d:<9.2} | {d:.2}/{d:.2}\n" ++
                "  reverb/lufs:   {s} ({d:.1}) | {s} ({d:.1})\n" ++
                "  style_cosine:  {d:.4}\n",
            .{
                va.id,                         vb.id,
                va.locale.code(),              vb.locale.code(),
                va.formant.base_f0_hz,         vb.formant.base_f0_hz,
                va.prosody.speaking_rate,      vb.prosody.speaking_rate,
                va.prosody.pitch_semitones,    vb.prosody.pitch_semitones,
                va.prosody.formant_shift,      vb.prosody.formant_shift,
                va.traits.depth,               va.traits.warmth,
                vb.traits.depth,               vb.traits.warmth,
                va.traits.rasp,                va.traits.breathiness,
                vb.traits.rasp,                vb.traits.breathiness,
                @tagName(va.fx.reverb_preset), va.fx.loudness_lufs,
                @tagName(vb.fx.reverb_preset), vb.fx.loudness_lufs,
                sim,
            },
        );
        return;
    }

    if (std.mem.eql(u8, sub, "pack") and args.len >= 2) {
        var out_path: []const u8 = "voice.zvoice";
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
                i += 1;
                out_path = args[i];
            }
        }
        var v = try loadVoiceAuto(gpa, io, &engine, args[1]);
        defer v.deinit(gpa);
        const bytes = try tts.voice.pack.writeZvoice(gpa, &v);
        defer gpa.free(bytes);
        try writeFileAll(io, out_path, bytes);
        try out.print("packed {s} ({d} bytes)\n", .{ out_path, bytes.len });
        return;
    }

    if (std.mem.eql(u8, sub, "blend")) {
        var comps: std.ArrayList(tts.voice.Voice.BlendComponent) = .empty;
        defer comps.deinit(gpa);
        var name: []const u8 = "blended";
        var out_path: []const u8 = "blended.zvoice";
        var traits: tts.voice.Voice.Traits = .{};
        var prosody: tts.voice.Voice.Prosody = .{};
        var fx: tts.voice.Voice.FxSpec = .{};
        var locale_opt: ?tts.Locale = null;

        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--from") and i + 1 < args.len) {
                i += 1;
                const spec = args[i];
                if (std.mem.indexOfScalar(u8, spec, ':')) |col| {
                    const w = try std.fmt.parseFloat(f32, spec[col + 1 ..]);
                    try comps.append(gpa, .{ .voice_id = spec[0..col], .weight = w });
                } else {
                    try comps.append(gpa, .{ .voice_id = spec, .weight = 1.0 });
                }
            } else if (std.mem.eql(u8, args[i], "--name") and i + 1 < args.len) {
                i += 1;
                name = args[i];
            } else if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
                i += 1;
                out_path = args[i];
            } else if (std.mem.eql(u8, args[i], "--pitch") and i + 1 < args.len) {
                i += 1;
                prosody.pitch_semitones = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--rate") and i + 1 < args.len) {
                i += 1;
                prosody.speaking_rate = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--formant-shift") and i + 1 < args.len) {
                i += 1;
                prosody.formant_shift = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--pause-scale") and i + 1 < args.len) {
                i += 1;
                prosody.pause_scale = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--age") and i + 1 < args.len) {
                i += 1;
                traits.age = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--depth") and i + 1 < args.len) {
                i += 1;
                traits.depth = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--warmth") and i + 1 < args.len) {
                i += 1;
                traits.warmth = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--rasp") and i + 1 < args.len) {
                i += 1;
                traits.rasp = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--breathiness") and i + 1 < args.len) {
                i += 1;
                traits.breathiness = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--reverb") and i + 1 < args.len) {
                i += 1;
                fx.reverb_preset = tts.voice.Voice.ReverbPresetKind.parse(args[i]);
                if (fx.reverb_wet == 0.0) fx.reverb_wet = 0.20;
            } else if (std.mem.eql(u8, args[i], "--reverb-wet") and i + 1 < args.len) {
                i += 1;
                fx.reverb_wet = try std.fmt.parseFloat(f32, args[i]);
            } else if (std.mem.eql(u8, args[i], "--divine")) {
                fx.divine_enabled = true;
            } else if (std.mem.eql(u8, args[i], "--locale") and i + 1 < args.len) {
                i += 1;
                locale_opt = tts.Locale.parse(args[i]);
            }
        }
        var v = try engine.blendVoices(name, comps.items, traits, prosody, fx);
        defer v.deinit(gpa);
        if (locale_opt) |loc| v.locale = loc;
        const bytes = try tts.voice.pack.writeZvoice(gpa, &v);
        defer gpa.free(bytes);
        try writeFileAll(io, out_path, bytes);
        try out.print("created blended voice {s} -> {s} ({d} bytes)\n", .{ name, out_path, bytes.len });
        return;
    }

    if (std.mem.eql(u8, sub, "clone")) {
        var ref_path: ?[]const u8 = null;
        var name: []const u8 = "cloned";
        var out_path: []const u8 = "cloned.zvoice";
        var refine: u32 = 15;
        var locale: tts.Locale = .en;
        var i: usize = 1;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--ref") and i + 1 < args.len) {
                i += 1;
                ref_path = args[i];
            } else if (std.mem.eql(u8, args[i], "--name") and i + 1 < args.len) {
                i += 1;
                name = args[i];
            } else if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
                i += 1;
                out_path = args[i];
            } else if (std.mem.eql(u8, args[i], "--refine-steps") and i + 1 < args.len) {
                i += 1;
                refine = try std.fmt.parseInt(u32, args[i], 10);
            } else if (std.mem.eql(u8, args[i], "--locale") and i + 1 < args.len) {
                i += 1;
                locale = tts.Locale.parse(args[i]);
            }
        }
        const rp = ref_path orelse return error.MissingReferenceAudio;
        const wav_bytes = try readFileAll(gpa, io, rp);
        defer gpa.free(wav_bytes);
        var cloned = try tts.voice.clone.cloneFromAudioBytes(gpa, wav_bytes, .{ .name = name, .id = name, .locale = locale, .refine_steps = refine });
        defer cloned.voice.deinit(gpa);
        const packed_bytes = try tts.voice.pack.writeZvoice(gpa, &cloned.voice);
        defer gpa.free(packed_bytes);
        try writeFileAll(io, out_path, packed_bytes);
        try out.print("cloned {s} (F0={d:.1} Hz, speech={d:.2}s) -> {s} ({d} bytes)\n", .{
            name,
            cloned.diagnostics.estimated_f0_hz,
            cloned.diagnostics.speech_duration_sec,
            out_path,
            packed_bytes.len,
        });
        return;
    }

    try out.print("Unknown voice subcommand: {s} (expected: list, aliases, audition, inspect, diff, validate, blend, clone, pack)\n", .{sub});
    return error.UnknownSubcommand;
}

fn cmdPhonemize(gpa: std.mem.Allocator, out: *std.Io.Writer, args: []const []const u8) !void {
    var text: ?[]const u8 = null;
    var locale: tts.Locale = .en;
    var strict_markup = false;
    var as_json = false;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if ((std.mem.eql(u8, args[i], "--locale") or std.mem.eql(u8, args[i], "-l")) and i + 1 < args.len) {
            i += 1;
            locale = tts.Locale.parse(args[i]);
        } else if (std.mem.eql(u8, args[i], "--strict-markup")) {
            strict_markup = true;
        } else if (std.mem.eql(u8, args[i], "--json")) {
            as_json = true;
        } else if (text == null and args[i].len > 0 and args[i][0] != '-') {
            text = args[i];
        }
    }
    const input = text orelse return error.MissingText;
    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();
    var g2p = try tts.g2p.frontend.phonemize(gpa, input, .{
        .locale = locale,
        .strict_markup = strict_markup,
        .secondary_lexicon = &engine.global_lexicon,
    });
    defer g2p.deinit(gpa);
    if (as_json) {
        try out.print("{{\"locale\":\"{s}\",\"segments\":{d},\"ipa\":\"", .{ locale.code(), g2p.segments.len });
        for (g2p.full_ipa) |c| switch (c) {
            '"' => try out.writeAll("\\\""),
            '\\' => try out.writeAll("\\\\"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            else => try out.writeByte(c),
        };
        try out.writeAll("\"}\n");
    } else {
        try out.print("/{s}/\n", .{g2p.full_ipa});
    }
}

fn cmdBatch(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8) !void {
    if (args.len == 0) return error.MissingManifest;
    var eng_pref: tts.voice.Voice.EnginePreference = .auto;
    var force_rebuild = false;
    var force_vtt = false;
    var force_srt = false;
    var workers: usize = 2;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--engine") and i + 1 < args.len) {
            i += 1;
            eng_pref = tts.voice.Voice.EnginePreference.parse(args[i]);
        } else if (std.mem.eql(u8, args[i], "--workers") and i + 1 < args.len) {
            i += 1;
            workers = try std.fmt.parseInt(usize, args[i], 10);
        } else if (std.mem.eql(u8, args[i], "--force")) {
            force_rebuild = true;
        } else if (std.mem.eql(u8, args[i], "--vtt")) {
            force_vtt = true;
        } else if (std.mem.eql(u8, args[i], "--srt")) {
            force_srt = true;
        }
    }
    const raw = try readFileAll(gpa, io, args[0]);
    defer gpa.free(raw);
    var manifest = try tts.batch.Pipeline.parseManifest(gpa, raw);
    defer manifest.deinit(gpa);
    if (force_vtt) manifest.emit_vtt = true;
    if (force_srt) manifest.emit_srt = true;

    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();

    const summary = try tts.batch.Pipeline.runBatchParallel(gpa, io, &engine, &manifest, eng_pref, force_rebuild, workers);
    const total_s = @as(f64, @floatFromInt(summary.total_duration_ms)) / 1000.0;
    try out.print("batch complete: {d} generated, {d} cached ({d} total, {d:.2}s audio), {d} bytes written -> {s}\n", .{
        summary.generated,
        summary.cached,
        summary.total,
        total_s,
        summary.bytes_written,
        manifest.manifest_out,
    });
}

fn cmdDialogue(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8) !void {
    if (args.len == 0) return error.MissingManifest;
    var out_path: []const u8 = "scene.wav";
    var fmt_str: ?[]const u8 = null;
    var vtt_path: ?[]const u8 = null;
    var srt_path: ?[]const u8 = null;
    var eng_pref: tts.voice.Voice.EnginePreference = .auto;
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
            i += 1;
            out_path = args[i];
        } else if ((std.mem.eql(u8, args[i], "-f") or std.mem.eql(u8, args[i], "--format")) and i + 1 < args.len) {
            i += 1;
            fmt_str = args[i];
        } else if (std.mem.eql(u8, args[i], "--vtt") and i + 1 < args.len) {
            i += 1;
            vtt_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--srt") and i + 1 < args.len) {
            i += 1;
            srt_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--engine") and i + 1 < args.len) {
            i += 1;
            eng_pref = tts.voice.Voice.EnginePreference.parse(args[i]);
        }
    }
    const raw = try readFileAll(gpa, io, args[0]);
    defer gpa.free(raw);
    var script = try tts.batch.Dialogue.parseScriptJson(gpa, raw);
    defer script.deinit(gpa);

    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();

    var rendered = try tts.batch.Dialogue.renderDialogueWithIo(gpa, io, &engine, &script, eng_pref);
    defer rendered.deinit(gpa);

    const fmt = if (fmt_str) |fs| try tts.OutputFormat.parse(fs) else if (std.mem.endsWith(u8, out_path, ".flac")) tts.OutputFormat.flac else if (std.mem.endsWith(u8, out_path, ".aiff") or std.mem.endsWith(u8, out_path, ".aif")) tts.OutputFormat.aiff else if (std.mem.endsWith(u8, out_path, ".pcm")) tts.OutputFormat.pcm_s16 else tts.OutputFormat.wav_s16;
    const encoded = try rendered.encodeFormat(gpa, fmt);
    defer gpa.free(encoded);
    try writeFileAll(io, out_path, encoded);

    if (vtt_path) |vp| {
        const vtt = try rendered.renderWebVtt(gpa);
        defer gpa.free(vtt);
        try writeFileAll(io, vp, vtt);
    }
    if (srt_path) |sp| {
        const srt = try rendered.renderSrt(gpa);
        defer gpa.free(srt);
        try writeFileAll(io, sp, srt);
    }

    const frames = rendered.samples.len / @max(@as(usize, rendered.channels), 1);
    const dur_s = @as(f64, @floatFromInt(frames)) / @as(f64, @floatFromInt(rendered.sample_rate));
    try out.print("rendered dialogue ({d} turns, {d}ch, {d:.2}s, {d} bytes, format={s}) -> {s}\n", .{
        rendered.timings.len,
        rendered.channels,
        dur_s,
        encoded.len,
        @tagName(fmt),
        out_path,
    });
}

fn cmdServe(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8, studio: bool, default_port: u16) !void {
    var host_str: []const u8 = "127.0.0.1";
    var port: u16 = default_port;
    var lexicon_path: ?[]const u8 = null;
    var kokoro_path: ?[]const u8 = null;
    var vits_path: ?[]const u8 = null;
    var i: usize = 0;
    while (i < args.len) : (i += 1) {
        if (std.mem.eql(u8, args[i], "--host") and i + 1 < args.len) {
            i += 1;
            host_str = args[i];
        } else if (std.mem.eql(u8, args[i], "--port") and i + 1 < args.len) {
            i += 1;
            port = try std.fmt.parseInt(u16, args[i], 10);
        } else if (std.mem.eql(u8, args[i], "--lexicon") and i + 1 < args.len) {
            i += 1;
            lexicon_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--kokoro") and i + 1 < args.len) {
            i += 1;
            kokoro_path = args[i];
        } else if (std.mem.eql(u8, args[i], "--vits") and i + 1 < args.len) {
            i += 1;
            vits_path = args[i];
        }
    }

    var engine = try tts.TtsEngine.init(gpa, .{});
    defer engine.deinit();
    if (lexicon_path) |lp| {
        const lbytes = try readFileAll(gpa, io, lp);
        defer gpa.free(lbytes);
        try engine.loadLexiconJson(lbytes, .en);
    }
    if (kokoro_path) |kp| {
        const kbytes = try readFileAll(gpa, io, kp);
        defer gpa.free(kbytes);
        try engine.loadKokoroBytes(kbytes);
    }
    if (vits_path) |vp| {
        const vbytes = try readFileAll(gpa, io, vp);
        defer gpa.free(vbytes);
        try engine.loadVitsBytes(vbytes);
    }

    const ip = try server_mod.parseHostIpv4(host_str);
    var srv = try server_mod.ServerHandle.start(gpa, &engine, .{
        .host = ip,
        .port = port,
        .studio_enabled = studio,
    });
    defer srv.stop();

    if (studio) {
        try out.print("zig-tts Voice Designer Studio listening on http://{s}:{d}/\n", .{ host_str, srv.port() });
    } else {
        try out.print("zig-tts OpenAI TTS Server listening on http://{s}:{d}/v1/audio/speech\n", .{ host_str, srv.port() });
    }
    try out.flush();

    // Sleep cleanly until interrupted
    while (true) {
        try io.sleep(.fromSeconds(60), .awake);
    }
}

fn cmdModels(gpa: std.mem.Allocator, io: std.Io, environ: *std.process.Environ.Map, out: *std.Io.Writer, args: []const []const u8) !void {
    const sub: []const u8 = if (args.len > 0) args[0] else "list";
    if (std.mem.eql(u8, sub, "list")) {
        var as_json = false;
        for (args[1..]) |a| {
            if (std.mem.eql(u8, a, "--json")) as_json = true;
        }
        if (as_json) {
            try out.writeByte('[');
            for (tts.model.hub.catalog, 0..) |p, idx| {
                if (idx > 0) try out.writeByte(',');
                try out.print("{{\"alias\":\"{s}\",\"engine\":\"{s}\",\"locale\":\"{s}\",\"license\":\"{s}\",\"approx_mb\":{d}}}", .{
                    p.alias,
                    p.engine,
                    p.locale,
                    p.license,
                    p.approx_mb,
                });
            }
            try out.writeAll("]\n");
        } else {
            for (tts.model.hub.catalog) |p| {
                try out.print("{s:<20} {s:<8} {s:<10} {d:>4} MB  {s}\n", .{
                    p.alias,
                    p.engine,
                    p.license,
                    p.approx_mb,
                    p.description,
                });
            }
        }
        return;
    }
    if (std.mem.eql(u8, sub, "get") and args.len >= 2) {
        const alias = args[1];
        var cache_dir: ?[]const u8 = environ.get("ZTTS_CACHE_DIR");
        var force = false;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--cache") and i + 1 < args.len) {
                i += 1;
                cache_dir = args[i];
            } else if (std.mem.eql(u8, args[i], "--force")) {
                force = true;
            }
        }
        const dl = try tts.model.hub.downloadPreset(gpa, io, alias, cache_dir, force);
        defer gpa.free(dl.path);
        try out.print("{s} {s} ({d} bytes, sha256={s})\n", .{
            if (dl.cached) "cached" else "downloaded",
            dl.path,
            dl.bytes,
            dl.sha256_hex,
        });
        return;
    }
    if (std.mem.eql(u8, sub, "verify") and args.len >= 2) {
        var expected: ?[]const u8 = null;
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if (std.mem.eql(u8, args[i], "--sha256") and i + 1 < args.len) {
                i += 1;
                expected = args[i];
            } else if (expected == null and args[i].len == 64) {
                expected = args[i];
            }
        }
        const hex = try tts.model.hub.fileSha256Hex(io, args[1]);
        if (expected) |exp| {
            if (!std.ascii.eqlIgnoreCase(&hex, exp)) {
                try out.print("MISMATCH {s}\n  expected: {s}\n  actual:   {s}\n", .{ args[1], exp, hex });
                return error.ChecksumMismatch;
            }
            try out.print("OK {s}  {s}\n", .{ hex, args[1] });
        } else {
            try out.print("{s}  {s}\n", .{ hex, args[1] });
        }
        return;
    }
    if (std.mem.eql(u8, sub, "quantize") and args.len >= 2) {
        var out_path: []const u8 = "model-q8_0.gguf";
        var i: usize = 2;
        while (i < args.len) : (i += 1) {
            if ((std.mem.eql(u8, args[i], "-o") or std.mem.eql(u8, args[i], "--output")) and i + 1 < args.len) {
                i += 1;
                out_path = args[i];
            }
        }
        const st_bytes = try readFileAll(gpa, io, args[1]);
        defer gpa.free(st_bytes);
        const gguf = try tts.model.hub.quantizeSafetensorsToGgufQ8(gpa, st_bytes, "kokoro");
        defer gpa.free(gguf);
        try writeFileAll(io, out_path, gguf);
        try out.print("quantized {s} -> {s} ({d} bytes)\n", .{ args[1], out_path, gguf.len });
        return;
    }

    try out.print("Unknown models subcommand: {s} (expected: list, get, verify, quantize)\n", .{sub});
    return error.UnknownSubcommand;
}

fn cmdAnalyze(gpa: std.mem.Allocator, io: std.Io, out: *std.Io.Writer, args: []const []const u8) !void {
    var path: ?[]const u8 = null;
    var as_json = false;
    for (args) |a| {
        if (std.mem.eql(u8, a, "--json")) {
            as_json = true;
        } else if (path == null and a.len > 0 and a[0] != '-') {
            path = a;
        }
    }
    const audio_path = path orelse return error.MissingInput;
    const raw = try readFileAll(gpa, io, audio_path);
    defer gpa.free(raw);
    var dec = try tts.fx.master.decodeAudioBytes(gpa, raw);
    defer dec.deinit(gpa);
    const st = tts.fx.master.analyzePcm(dec.mono_pcm, dec.sample_rate);
    if (as_json) {
        try out.writeAll("{\"file\":\"");
        for (audio_path) |c| switch (c) {
            '"' => try out.writeAll("\\\""),
            '\\' => try out.writeAll("\\\\"),
            '\n' => try out.writeAll("\\n"),
            '\r' => try out.writeAll("\\r"),
            '\t' => try out.writeAll("\\t"),
            else => try out.writeByte(c),
        };
        try out.print("\",\"sample_rate\":{d},\"channels\":{d},\"frames\":{d},\"duration_sec\":{d:.4},\"rms_db\":{d:.2},\"peak_db\":{d:.2},\"clipped_samples\":{d},\"silence_ratio\":{d:.4}}}\n", .{
            dec.sample_rate,
            dec.channels,
            dec.mono_pcm.len,
            st.duration_sec,
            st.rms_db,
            st.peak_db,
            st.clipped_samples,
            st.silence_ratio,
        });
    } else {
        try out.print("{s}: {d:.2}s, {d} Hz, {d}ch, {d} frames, rms={d:.1} dBFS, peak={d:.1} dBFS, clipped={d}, silence={d:.1}%\n", .{
            audio_path,
            st.duration_sec,
            dec.sample_rate,
            dec.channels,
            dec.mono_pcm.len,
            st.rms_db,
            st.peak_db,
            st.clipped_samples,
            st.silence_ratio * 100.0,
        });
    }
}

fn containsIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    if (needle.len == 0) return true;
    if (needle.len > haystack.len) return false;
    var i: usize = 0;
    while (i + needle.len <= haystack.len) : (i += 1) {
        if (std.ascii.eqlIgnoreCase(haystack[i .. i + needle.len], needle)) return true;
    }
    return false;
}

test {
    _ = server_mod;
    _ = audio;
}
