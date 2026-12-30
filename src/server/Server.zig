//! Local `zig-http` server hosting BOTH:
//! - OpenAI-compatible TTS API (`POST /v1/audio/speech`, `GET /v1/models`, `GET /v1/audio/voices`, `GET /health`)
//! - Interactive Voice Designer Studio (`GET /`, `GET /api/voices`, `POST /api/preview`, `POST /api/export`, `POST /api/clone`)
const std = @import("std");
const http = @import("http");
const tts = @import("tts");

const studio_html: []const u8 = @embedFile("studio_index.html");

pub const ServerOptions = struct {
    host: [4]u8 = .{ 127, 0, 0, 1 },
    port: u16 = 8080,
    threads: usize = 2,
    studio_enabled: bool = true,
    max_body_bytes: usize = 32 * 1024 * 1024,
};

pub const AppState = struct {
    allocator: std.mem.Allocator,
    engine: *const tts.TtsEngine,
    opts: ServerOptions,
    started_at: std.Io.Timestamp,
    requests_total: std.atomic.Value(u64) = std.atomic.Value(u64).init(0),
    synth_total: std.atomic.Value(u64) = std.atomic.Value(u64).init(0),
    audio_ms_total: std.atomic.Value(u64) = std.atomic.Value(u64).init(0),
};

pub const ServerHandle = struct {
    http_server: *http.Server,
    state: *AppState,

    pub fn start(allocator: std.mem.Allocator, engine: *const tts.TtsEngine, opts: ServerOptions) !ServerHandle {
        const state = try allocator.create(AppState);
        errdefer allocator.destroy(state);
        const clock_io = std.Io.Threaded.global_single_threaded.io();
        state.* = .{
            .allocator = allocator,
            .engine = engine,
            .opts = opts,
            .started_at = std.Io.Clock.awake.now(clock_io),
        };

        const srv = try allocator.create(http.Server);
        errdefer allocator.destroy(srv);
        srv.* = http.Server.init(allocator, .{
            .address = .{ .ip = opts.host, .port = opts.port },
            .threads = @max(1, @min(opts.threads, 4)),
            .max_body_bytes = opts.max_body_bytes,
            .request_timeout_ms = 120_000,
        }, .{
            .context = state,
            .handle = handleRequest,
        });
        try srv.start();
        return .{ .http_server = srv, .state = state };
    }

    pub fn port(self: *const ServerHandle) u16 {
        return self.http_server.port;
    }

    pub fn stop(self: *ServerHandle) void {
        self.http_server.stop();
        self.state.allocator.destroy(self.http_server);
        self.state.allocator.destroy(self.state);
    }
};

fn handleRequest(raw_ctx: *anyopaque, _: *http.Ctx, req: *const http.Request, res: *http.Response) void {
    const state: *AppState = @ptrCast(@alignCast(raw_ctx));
    _ = state.requests_total.fetchAdd(1, .monotonic);
    const path = req.target[0 .. std.mem.indexOfScalar(u8, req.target, '?') orelse req.target.len];

    // CORS headers for browser studio & local game dev servers
    res.addHeader("Access-Control-Allow-Origin: *") catch {};
    res.addHeader("Access-Control-Allow-Methods: GET, POST, OPTIONS") catch {};
    res.addHeader("Access-Control-Allow-Headers: Content-Type, Authorization") catch {};
    res.addHeader("Access-Control-Expose-Headers: X-TTS-LUFS, X-TTS-RMS-dB, X-TTS-Duration-Sec, X-TTS-Channels, X-TTS-IPA, X-TTS-RTF, X-TTS-True-Peak-dB, X-TTS-Engine, X-TTS-Sample-Rate, X-TTS-Stream-Clauses, X-TTS-Dialogue-Turns, X-TTS-Clone-F0, X-TTS-Clone-Duration, Content-Disposition") catch {};

    if (req.method == .OPTIONS) {
        res.status = 204;
        return;
    }

    if (std.mem.eql(u8, path, "/health")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        const body = std.fmt.allocPrint(res.gpa, "{{\"status\":\"ok\",\"service\":\"zig-tts\",\"version\":\"{f}\",\"backends\":{{\"kokoro\":{},\"vits\":{},\"formant\":true}}}}\n", .{
            tts.version,
            state.engine.hasKokoro(),
            state.engine.hasVits(),
        }) catch return;
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody(body) catch {};
        return;
    }

    if (std.mem.eql(u8, path, "/api/metrics")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        const reqs = state.requests_total.load(.monotonic);
        const synths = state.synth_total.load(.monotonic);
        const ms = state.audio_ms_total.load(.monotonic);
        const clock_io = std.Io.Threaded.global_single_threaded.io();
        const up_ns = state.started_at.durationTo(std.Io.Clock.awake.now(clock_io)).nanoseconds;
        const up_sec: f64 = if (up_ns > 0) @as(f64, @floatFromInt(up_ns)) / 1_000_000_000.0 else 0.0;
        const body = std.fmt.allocPrint(res.gpa, "{{\"requests\":{d},\"syntheses\":{d},\"audio_seconds\":{d:.2},\"uptime_seconds\":{d:.1},\"presets\":{d},\"backends\":{{\"kokoro\":{},\"vits\":{},\"formant\":true}}}}\n", .{
            reqs,
            synths,
            @as(f64, @floatFromInt(ms)) / 1000.0,
            up_sec,
            tts.voice.presets.builtin_presets.len,
            state.engine.hasKokoro(),
            state.engine.hasVits(),
        }) catch return;
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody(body) catch {};
        return;
    }

    if (std.mem.eql(u8, path, "/api/aliases")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        handleListAliases(res);
        return;
    }

    if (std.mem.eql(u8, path, "/openapi.json")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody(openapi_spec_json) catch {};
        return;
    }

    if (std.mem.eql(u8, path, "/api/phonemize")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handlePhonemize(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/voice/validate")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleVoiceValidate(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/") and state.opts.studio_enabled) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        res.status = 200;
        res.content_type = "text/html; charset=utf-8";
        res.writeBody(studio_html) catch {};
        return;
    }

    if (std.mem.eql(u8, path, "/v1/models")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody("{\"object\":\"list\",\"data\":[{\"id\":\"kokoro-82m\",\"object\":\"model\"},{\"id\":\"vits-piper\",\"object\":\"model\"},{\"id\":\"formant-builtin\",\"object\":\"model\"}]}\n") catch {};
        return;
    }

    if (std.mem.eql(u8, path, "/v1/audio/voices") or std.mem.eql(u8, path, "/api/voices")) {
        if (req.method != .GET) return writeMethodNotAllowed(res, "GET, OPTIONS");
        handleListVoices(req, res);
        return;
    }

    if (req.method == .GET and std.mem.startsWith(u8, path, "/api/voices/")) {
        const rest = path["/api/voices/".len..];
        if (std.mem.endsWith(u8, rest, "/audition")) {
            const vid = rest[0 .. rest.len - "/audition".len];
            handleVoiceAudition(state, req, vid, res);
            return;
        }
        if (std.mem.endsWith(u8, rest, "/export")) {
            const vid = rest[0 .. rest.len - "/export".len];
            const want_json = if (queryParam(req.target, "format")) |fv| std.ascii.eqlIgnoreCase(fv, "json") else false;
            handleVoiceExportPreset(state, vid, want_json, res);
            return;
        }
        if (std.mem.endsWith(u8, rest, "/similar")) {
            const vid = rest[0 .. rest.len - "/similar".len];
            const lim: usize = if (queryParam(req.target, "limit")) |ls|
                @max(1, @min(30, std.fmt.parseInt(usize, ls, 10) catch 5))
            else
                5;
            handleVoiceSimilar(state, vid, lim, res);
            return;
        }
        if (std.mem.endsWith(u8, rest, "/similarity")) {
            const vid = rest[0 .. rest.len - "/similarity".len];
            const other = queryParam(req.target, "with") orelse {
                writeError(res, 400, "Missing required query parameter `with`");
                return;
            };
            handleVoiceSimilarity(state, vid, other, res);
            return;
        }
        if (rest.len > 0 and std.mem.indexOfScalar(u8, rest, '/') == null) {
            handleVoiceGetPreset(state, rest, res);
            return;
        }
    }

    if (std.mem.eql(u8, path, "/v1/audio/speech")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleOpenAiSpeech(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/preview")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleStudioPreview(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/export")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleStudioExport(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/clone")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleStudioClone(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/blend")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleStudioBlend(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/dialogue")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleDialogue(state, req, res);
        return;
    }

    if (std.mem.eql(u8, path, "/api/analyze")) {
        if (req.method != .POST) return writeMethodNotAllowed(res, "POST, OPTIONS");
        handleAnalyzeAudio(state, req, res);
        return;
    }

    writeError(res, 404, "Not found");
}

fn handleListVoices(req: *const http.Request, res: *http.Response) void {
    const pack_filter = if (queryParam(req.target, "pack")) |pf| percentDecodeAlloc(res.gpa, pf) catch pf else null;
    const locale_filter = if (queryParam(req.target, "locale")) |lf| percentDecodeAlloc(res.gpa, lf) catch lf else null;
    const q_filter = if (queryParam(req.target, "q")) |qf| percentDecodeAlloc(res.gpa, qf) catch qf else null;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.append(res.gpa, '[') catch return;
    var count: usize = 0;
    for (tts.voice.presets.builtin_presets) |p| {
        if (pack_filter) |pf| {
            if (!containsIgnoreCase(p.pack_name, pf)) continue;
        }
        if (locale_filter) |lf| {
            var loc_needle_buf: [24]u8 = undefined;
            const needle = std.fmt.bufPrint(&loc_needle_buf, "\"locale\":\"{s}\"", .{lf}) catch continue;
            if (!containsIgnoreCase(p.json, needle)) continue;
        }
        if (q_filter) |qf| {
            if (!containsIgnoreCase(p.id, qf) and !containsIgnoreCase(p.json, qf)) continue;
        }
        if (count > 0) out.append(res.gpa, ',') catch return;
        out.appendSlice(res.gpa, p.json) catch return;
        count += 1;
    }
    out.append(res.gpa, ']') catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(out.items) catch {};
}

fn handleVoiceGetPreset(state: *AppState, voice_id: []const u8, res: *http.Response) void {
    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

    const json = tts.voice.pack.writeVoiceJson(state.allocator, &v) catch {
        writeError(res, 500, "Failed to serialize voice recipe");
        return;
    };
    defer state.allocator.free(json);
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(json) catch {};
}

fn resolveVoiceSpec(state: *AppState, voice_spec: []const u8) !tts.Voice {
    // Inline blend syntax in OpenAI `voice` field: `"settlers.jupiter:0.6+settlers.horus:0.4"`
    if (std.mem.indexOfScalar(u8, voice_spec, '+') != null) {
        var comps: [16]tts.voice.Voice.BlendComponent = undefined;
        var count: usize = 0;
        var it = std.mem.splitScalar(u8, voice_spec, '+');
        while (it.next()) |part| {
            if (count >= 16) break;
            const trimmed = std.mem.trim(u8, part, " \t");
            if (trimmed.len == 0) continue;
            if (std.mem.indexOfScalar(u8, trimmed, ':')) |col| {
                const raw_w = std.fmt.parseFloat(f32, trimmed[col + 1 ..]) catch 1.0;
                const w = if (std.math.isFinite(raw_w) and raw_w >= 0.0) std.math.clamp(raw_w, 0.0, 100.0) else 1.0;
                comps[count] = .{ .voice_id = trimmed[0..col], .weight = w };
            } else {
                comps[count] = .{ .voice_id = trimmed, .weight = 1.0 };
            }
            count += 1;
        }
        if (count > 0) {
            return state.engine.blendVoices("inline_blend", comps[0..count], .{}, .{}, .{});
        }
    }
    return state.engine.loadPresetVoice(voice_spec);
}

fn handlePhonemize(state: *AppState, req: *const http.Request, res: *http.Response) void {
    const parsed = std.json.parseFromSlice(std.json.Value, res.gpa, req.body, .{}) catch {
        writeError(res, 400, "Invalid JSON body");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        writeError(res, 400, "Expected JSON object");
        return;
    }
    const obj = parsed.value.object;
    const text_v = obj.get("text") orelse {
        writeError(res, 400, "Missing `text` field");
        return;
    };
    if (text_v != .string or text_v.string.len == 0) {
        writeError(res, 400, "`text` must be a non-empty string");
        return;
    }
    const loc = if (obj.get("locale")) |lv| (if (lv == .string) tts.Locale.parse(lv.string) else tts.Locale.en) else tts.Locale.en;
    const strict_markup = if (obj.get("strict_markup")) |sv| (sv == .bool and sv.bool) else false;
    var req_lex: ?tts.g2p.lexicon.Lexicon = null;
    defer if (req_lex) |*rl| rl.deinit();
    if (obj.get("lexicon")) |lxv| {
        if (lxv == .object) {
            if (std.json.Stringify.valueAlloc(res.gpa, lxv, .{})) |lx_json| {
                defer res.gpa.free(lx_json);
                var rl = tts.g2p.lexicon.Lexicon.init(state.allocator);
                rl.loadJson(lx_json, loc) catch {};
                req_lex = rl;
            } else |_| {}
        }
    }
    var g2p = tts.g2p.frontend.phonemize(state.allocator, text_v.string, .{
        .locale = loc,
        .strict_markup = strict_markup,
        .lexicon = if (req_lex) |*rl| rl else null,
        .secondary_lexicon = &state.engine.global_lexicon,
    }) catch {
        writeError(res, 400, "Phonemization failed");
        return;
    };
    defer g2p.deinit(state.allocator);

    const stripped = tts.g2p.markup.stripMarkup(state.allocator, text_v.string) catch null;
    defer if (stripped) |s| state.allocator.free(s);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.appendSlice(res.gpa, "{\"locale\":\"") catch return;
    out.appendSlice(res.gpa, loc.code()) catch return;
    out.appendSlice(res.gpa, "\",\"ipa\":\"") catch return;
    appendJsonEscaped(&out, res.gpa, g2p.full_ipa);
    if (stripped) |st| {
        out.appendSlice(res.gpa, "\",\"stripped\":\"") catch return;
        appendJsonEscaped(&out, res.gpa, st);
    }
    const tail = std.fmt.allocPrint(res.gpa, "\",\"segments\":{d}}}\n", .{g2p.segments.len}) catch return;
    out.appendSlice(res.gpa, tail) catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(out.items) catch {};
}

fn handleOpenAiSpeech(state: *AppState, req: *const http.Request, res: *http.Response) void {
    const parsed = std.json.parseFromSlice(std.json.Value, res.gpa, req.body, .{}) catch {
        writeError(res, 400, "Invalid JSON body");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        writeError(res, 400, "Expected JSON object");
        return;
    }
    const obj = parsed.value.object;
    const input_v = obj.get("input") orelse {
        writeError(res, 400, "Missing required `input` field");
        return;
    };
    if (input_v != .string or input_v.string.len == 0) {
        writeError(res, 400, "`input` must be a non-empty string");
        return;
    }
    const voice_id = if (obj.get("voice")) |vv| (if (vv == .string) vv.string else "narrator") else "narrator";
    const fmt_s = if (obj.get("response_format")) |fv| (if (fv == .string) fv.string else "wav") else "wav";
    const fmt = tts.OutputFormat.parse(fmt_s) catch {
        writeError(res, 400, "Unsupported response_format (supported: wav, wav_f32, flac, aiff, adpcm, pcm, pcm_f32)");
        return;
    };
    const eng_pref: tts.voice.Voice.EnginePreference = if (obj.get("model")) |mv| (if (mv == .string) blk: {
        if (containsIgnoreCase(mv.string, "formant")) break :blk .formant;
        if (containsIgnoreCase(mv.string, "kokoro")) break :blk .kokoro;
        if (containsIgnoreCase(mv.string, "vits") or containsIgnoreCase(mv.string, "piper")) break :blk .vits;
        break :blk .auto;
    } else .auto) else .auto;
    const locale_opt: ?tts.Locale = if (obj.get("locale")) |lv| (if (lv == .string) tts.Locale.parse(lv.string) else null) else null;
    const sample_rate: u32 = if (obj.get("sample_rate")) |srv| (if (srv == .integer and srv.integer >= 8000 and srv.integer <= 192000) @intCast(srv.integer) else 0) else 0;
    const seed: u64 = if (obj.get("seed")) |sv| (if (sv == .integer and sv.integer > 0) @intCast(sv.integer) else 1) else 1;
    const apply_fx: bool = if (obj.get("apply_fx")) |fv| (if (fv == .bool) fv.bool else true) else true;
    const strict_markup: bool = if (obj.get("strict_markup")) |sv| (sv == .bool and sv.bool) else false;
    const raw_speed: f32 = if (obj.get("speed")) |sv| switch (sv) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => 0.0,
    } else 0.0;
    var speed: f32 = if (std.math.isFinite(raw_speed) and raw_speed > 0.0) std.math.clamp(raw_speed, 0.4, 2.5) else 0.0;
    var style: ?[]const u8 = if (obj.get("style")) |sv| (if (sv == .string) sv.string else null) else null;
    const raw_pitch: f32 = if (obj.get("pitch_semitones")) |pv| switch (pv) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => 0.0,
    } else 0.0;
    var pitch_st: f32 = if (std.math.isFinite(raw_pitch)) std.math.clamp(raw_pitch, -12.0, 12.0) else 0.0;
    const pause_scale_opt: ?f32 = if (obj.get("pause_scale")) |pv| blk: {
        const raw: f32 = switch (pv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => break :blk null,
        };
        break :blk if (std.math.isFinite(raw)) std.math.clamp(raw, 0.25, 4.0) else null;
    } else null;
    if (obj.get("instructions")) |iv| {
        if (iv == .string and iv.string.len > 0) {
            const parsed_inst = parseInstructions(iv.string);
            if (style == null) style = parsed_inst.style;
            if (speed == 0.0 and parsed_inst.speed > 0.0) speed = parsed_inst.speed;
            pitch_st = std.math.clamp(pitch_st + parsed_inst.pitch_st, -12.0, 12.0);
        }
    }
    const want_stream = if (obj.get("stream")) |sv| (sv == .bool and sv.bool) else false;

    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);
    if (pause_scale_opt) |ps| v.prosody.pause_scale = ps;

    const synth_opts = tts.SynthOptions{
        .engine = eng_pref,
        .locale = locale_opt,
        .speed = speed,
        .style = style,
        .pitch_semitones = pitch_st,
        .sample_rate = sample_rate,
        .seed = seed,
        .apply_fx = apply_fx,
        .strict_markup = strict_markup,
    };

    if (want_stream) {
        const StreamCollector = struct {
            allocator: std.mem.Allocator,
            pcm: std.ArrayList(f32) = .empty,
            sample_rate: u32 = 24000,
            clauses: usize = 0,
            fn onChunk(raw: *anyopaque, chunk: tts.engine.StreamChunk) bool {
                const self: *@This() = @ptrCast(@alignCast(raw));
                self.sample_rate = chunk.sample_rate;
                self.clauses += 1;
                self.pcm.appendSlice(self.allocator, chunk.samples) catch return false;
                return true;
            }
        };
        var sc = StreamCollector{ .allocator = state.allocator };
        defer sc.pcm.deinit(state.allocator);
        _ = state.engine.synthesizeStream(&v, input_v.string, synth_opts, @ptrCast(&sc), StreamCollector.onChunk) catch {
            writeError(res, 500, "Streaming synthesis failed");
            return;
        };
        _ = state.synth_total.fetchAdd(1, .monotonic);
        _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, sc.pcm.items.len) * 1000 / @max(sc.sample_rate, 1)), .monotonic);
        const encoded = tts.fx.master.encode(state.allocator, sc.pcm.items, sc.sample_rate, fmt) catch {
            writeError(res, 500, "Audio encoding failed");
            return;
        };
        defer state.allocator.free(encoded);
        const st_stream = tts.fx.master.analyzePcm(sc.pcm.items, sc.sample_rate);
        if (std.fmt.allocPrint(res.gpa, "X-TTS-Stream-Clauses: {d}", .{sc.clauses})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        if (std.fmt.allocPrint(res.gpa, "X-TTS-Sample-Rate: {d}", .{sc.sample_rate})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        if (std.fmt.allocPrint(res.gpa, "X-TTS-Duration-Sec: {d:.3}", .{st_stream.duration_sec})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        if (std.fmt.allocPrint(res.gpa, "X-TTS-RMS-dB: {d:.1}", .{st_stream.rms_db})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        res.status = 200;
        res.content_type = fmt.mimeType();
        res.writeBody(encoded) catch {};
        return;
    }

    var audio_res = state.engine.synthesize(&v, input_v.string, synth_opts) catch {
        writeError(res, 500, "Synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, audio_res.samples.len) * 1000 / @max(audio_res.sample_rate, 1)), .monotonic);

    const encoded = audio_res.encode(state.allocator, fmt) catch {
        writeError(res, 500, "Audio encoding failed");
        return;
    };
    defer state.allocator.free(encoded);

    addAudioHeaders(res, &audio_res);
    res.status = 200;
    res.content_type = fmt.mimeType();
    res.writeBody(encoded) catch {};
}

fn handleStudioPreview(state: *AppState, req: *const http.Request, res: *http.Response) void {
    const parsed = std.json.parseFromSlice(std.json.Value, res.gpa, req.body, .{}) catch {
        writeError(res, 400, "Invalid preview payload");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        writeError(res, 400, "Expected JSON object");
        return;
    }
    const text_v = parsed.value.object.get("text") orelse {
        writeError(res, 400, "Missing text");
        return;
    };
    const voice_v = parsed.value.object.get("voice") orelse {
        writeError(res, 400, "Missing voice recipe");
        return;
    };
    if (text_v != .string or text_v.string.len == 0) {
        writeError(res, 400, "Empty text");
        return;
    }

    const vjson = std.json.Stringify.valueAlloc(res.gpa, voice_v, .{}) catch {
        writeError(res, 500, "Serialization failed");
        return;
    };
    defer res.gpa.free(vjson);

    var v = tts.voice.pack.parseVoiceJson(state.allocator, vjson) catch {
        writeError(res, 400, "Invalid voice recipe");
        return;
    };
    defer v.deinit(state.allocator);

    const p_obj = parsed.value.object;
    const style: ?[]const u8 = if (p_obj.get("style")) |sv| (if (sv == .string and sv.string.len > 0) sv.string else null) else null;
    const sr: u32 = if (p_obj.get("sample_rate")) |srv| (if (srv == .integer and srv.integer >= 8000 and srv.integer <= 192000) @intCast(srv.integer) else 0) else 0;
    const raw_speed: f32 = if (p_obj.get("speed")) |sv| switch (sv) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => 0.0,
    } else 0.0;
    const speed: f32 = if (std.math.isFinite(raw_speed) and raw_speed > 0.0) std.math.clamp(raw_speed, 0.4, 2.5) else 0.0;
    const raw_pitch: f32 = if (p_obj.get("pitch_semitones")) |pv| switch (pv) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => 0.0,
    } else 0.0;
    const pitch_st: f32 = if (std.math.isFinite(raw_pitch)) std.math.clamp(raw_pitch, -12.0, 12.0) else 0.0;
    const apply_fx: bool = if (p_obj.get("apply_fx")) |fv| (if (fv == .bool) fv.bool else true) else true;
    const strict_markup: bool = if (p_obj.get("strict_markup")) |mv| (mv == .bool and mv.bool) else false;
    const fmt_s = if (p_obj.get("format")) |fv| (if (fv == .string) fv.string else "wav") else "wav";
    const fmt = tts.OutputFormat.parse(fmt_s) catch .wav_s16;

    var audio_res = state.engine.synthesize(&v, text_v.string, .{
        .style = style,
        .speed = speed,
        .pitch_semitones = pitch_st,
        .sample_rate = sr,
        .apply_fx = apply_fx,
        .strict_markup = strict_markup,
    }) catch {
        writeError(res, 500, "Synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, audio_res.samples.len) * 1000 / @max(audio_res.sample_rate, 1)), .monotonic);

    const encoded = audio_res.encode(state.allocator, fmt) catch {
        writeError(res, 500, "Audio encode failed");
        return;
    };
    defer state.allocator.free(encoded);

    addAudioHeaders(res, &audio_res);
    res.status = 200;
    res.content_type = fmt.mimeType();
    res.writeBody(encoded) catch {};
}

fn handleStudioExport(state: *AppState, req: *const http.Request, res: *http.Response) void {
    var v = tts.voice.pack.parseVoiceJson(state.allocator, req.body) catch {
        writeError(res, 400, "Invalid voice JSON");
        return;
    };
    defer v.deinit(state.allocator);
    const packed_bytes = tts.voice.pack.writeZvoice(state.allocator, &v) catch {
        writeError(res, 500, "Failed to pack .zvoice");
        return;
    };
    defer state.allocator.free(packed_bytes);
    res.status = 200;
    res.content_type = "application/octet-stream";
    res.writeBody(packed_bytes) catch {};
}

fn handleStudioClone(state: *AppState, req: *const http.Request, res: *http.Response) void {
    const raw_name = if (queryParam(req.target, "name")) |nv| percentDecodeAlloc(res.gpa, nv) catch nv else "Studio Cloned Voice";
    const loc = if (queryParam(req.target, "locale")) |lv| tts.Locale.parse(lv) else tts.Locale.en;
    const steps: u32 = if (queryParam(req.target, "refine_steps")) |sv|
        @min(100, std.fmt.parseInt(u32, sv, 10) catch 15)
    else
        15;
    var cloned = tts.voice.clone.cloneFromAudioBytes(state.allocator, req.body, .{
        .name = raw_name,
        .id = "custom.studio_clone",
        .locale = loc,
        .refine_steps = steps,
    }) catch {
        writeError(res, 400, "Provide a valid WAV, FLAC, OGG, or AIFF recording (>= 1s of speech)");
        return;
    };
    defer cloned.voice.deinit(state.allocator);
    const packed_bytes = tts.voice.pack.writeZvoice(state.allocator, &cloned.voice) catch {
        writeError(res, 500, "Failed to pack cloned .zvoice");
        return;
    };
    defer state.allocator.free(packed_bytes);
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Clone-F0: {d:.1}", .{cloned.diagnostics.estimated_f0_hz})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Clone-Duration: {d:.2}", .{cloned.diagnostics.speech_duration_sec})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "application/octet-stream";
    res.writeBody(packed_bytes) catch {};
}

fn handleStudioBlend(state: *AppState, req: *const http.Request, res: *http.Response) void {
    const parsed = std.json.parseFromSlice(std.json.Value, res.gpa, req.body, .{}) catch {
        writeError(res, 400, "Invalid blend payload");
        return;
    };
    defer parsed.deinit();
    if (parsed.value != .object) {
        writeError(res, 400, "Expected JSON object");
        return;
    }
    const obj = parsed.value.object;
    const text_v = obj.get("text") orelse {
        writeError(res, 400, "Missing text");
        return;
    };
    const entries_v = obj.get("entries") orelse {
        writeError(res, 400, "Missing entries array");
        return;
    };
    if (text_v != .string or text_v.string.len == 0 or entries_v != .array or entries_v.array.items.len == 0) {
        writeError(res, 400, "Provide non-empty text and blend entries");
        return;
    }

    var comps: [16]tts.voice.Voice.BlendComponent = undefined;
    var count: usize = 0;
    for (entries_v.array.items) |item| {
        if (count >= 16 or item != .object) continue;
        const vid = item.object.get("voice_id") orelse continue;
        const wv = item.object.get("weight") orelse continue;
        if (vid != .string) continue;
        const w: f32 = switch (wv) {
            .float => |f| @floatCast(f),
            .integer => |n| @floatFromInt(n),
            else => 0.0,
        };
        if (!std.math.isFinite(w) or w <= 0.0) continue;
        comps[count] = .{ .voice_id = vid.string, .weight = std.math.clamp(w, 0.0, 100.0) };
        count += 1;
    }
    if (count == 0) {
        writeError(res, 400, "At least one blend entry must have positive weight");
        return;
    }
    const name = if (obj.get("name")) |nv| (if (nv == .string) nv.string else "studio_blend") else "studio_blend";
    const sr: u32 = if (obj.get("sample_rate")) |srv| (if (srv == .integer and srv.integer >= 8000 and srv.integer <= 192000) @intCast(srv.integer) else 0) else 0;
    const fmt_s = if (obj.get("format")) |fv| (if (fv == .string) fv.string else "wav") else "wav";
    const fmt = tts.OutputFormat.parse(fmt_s) catch .wav_s16;
    var v = state.engine.blendVoices(name, comps[0..count], .{}, .{}, .{}) catch {
        writeError(res, 400, "Blend failed");
        return;
    };
    defer v.deinit(state.allocator);

    var audio_res = state.engine.synthesize(&v, text_v.string, .{ .sample_rate = sr }) catch {
        writeError(res, 500, "Synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, audio_res.samples.len) * 1000 / @max(audio_res.sample_rate, 1)), .monotonic);

    const encoded = audio_res.encode(state.allocator, fmt) catch {
        writeError(res, 500, "Audio encode failed");
        return;
    };
    defer state.allocator.free(encoded);

    addAudioHeaders(res, &audio_res);
    res.status = 200;
    res.content_type = fmt.mimeType();
    res.writeBody(encoded) catch {};
}

fn handleDialogue(state: *AppState, req: *const http.Request, res: *http.Response) void {
    var script = tts.batch.Dialogue.parseScriptJson(state.allocator, req.body) catch {
        writeError(res, 400, "Invalid dialogue JSON script (expected { turns: [{ voice, text, pan? }] })");
        return;
    };
    defer script.deinit(state.allocator);

    var rendered = tts.batch.Dialogue.renderDialogue(state.allocator, state.engine, &script, .auto) catch {
        writeError(res, 500, "Dialogue synthesis failed");
        return;
    };
    defer rendered.deinit(state.allocator);

    const frames = rendered.samples.len / @max(@as(usize, rendered.channels), 1);
    const dur_ms = @as(u64, frames) * 1000 / @max(rendered.sample_rate, 1);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(dur_ms), .monotonic);

    if (std.fmt.allocPrint(res.gpa, "X-TTS-Dialogue-Turns: {d}", .{rendered.timings.len})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Duration-Sec: {d:.3}", .{@as(f64, @floatFromInt(dur_ms)) / 1000.0})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Sample-Rate: {d}", .{rendered.sample_rate})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Channels: {d}", .{rendered.channels})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}

    if (queryParam(req.target, "format")) |fmt_q| {
        if (std.ascii.eqlIgnoreCase(fmt_q, "vtt")) {
            const vtt = rendered.renderWebVtt(state.allocator) catch {
                writeError(res, 500, "WebVTT render failed");
                return;
            };
            defer state.allocator.free(vtt);
            res.status = 200;
            res.content_type = "text/vtt; charset=utf-8";
            res.writeBody(vtt) catch {};
            return;
        }
        if (std.ascii.eqlIgnoreCase(fmt_q, "srt")) {
            const srt = rendered.renderSrt(state.allocator) catch {
                writeError(res, 500, "SRT render failed");
                return;
            };
            defer state.allocator.free(srt);
            res.status = 200;
            res.content_type = "application/x-subrip; charset=utf-8";
            res.writeBody(srt) catch {};
            return;
        }
        if (tts.OutputFormat.parse(fmt_q)) |afmt| {
            const encoded = rendered.encodeFormat(state.allocator, afmt) catch {
                writeError(res, 500, "Audio encode failed");
                return;
            };
            defer state.allocator.free(encoded);
            res.status = 200;
            res.content_type = afmt.mimeType();
            res.writeBody(encoded) catch {};
            return;
        } else |_| {}
    }

    const wav = rendered.encodeWav(state.allocator) catch {
        writeError(res, 500, "WAV encode failed");
        return;
    };
    defer state.allocator.free(wav);

    res.status = 200;
    res.content_type = "audio/wav";
    res.writeBody(wav) catch {};
}

const InstructionOverrides = struct {
    style: ?[]const u8 = null,
    speed: f32 = 0.0,
    pitch_st: f32 = 0.0,
};

pub fn parseInstructions(text: []const u8) InstructionOverrides {
    var out: InstructionOverrides = .{};
    var lower_buf: [256]u8 = undefined;
    const n = @min(text.len, lower_buf.len);
    for (0..n) |i| lower_buf[i] = std.ascii.toLower(text[i]);
    const s = lower_buf[0..n];
    if (std.mem.indexOf(u8, s, "whisper") != null or std.mem.indexOf(u8, s, "quiet") != null) {
        out.style = "whisper";
        out.speed = 0.90;
    } else if (std.mem.indexOf(u8, s, "urgent") != null or std.mem.indexOf(u8, s, "alarm") != null) {
        out.style = "urgent";
        out.speed = 1.12;
    } else if (std.mem.indexOf(u8, s, "command") != null or std.mem.indexOf(u8, s, "authorit") != null or std.mem.indexOf(u8, s, "fierce") != null or std.mem.indexOf(u8, s, "angry") != null) {
        out.style = "commanding";
    } else if (std.mem.indexOf(u8, s, "cheer") != null or std.mem.indexOf(u8, s, "celebrat") != null or std.mem.indexOf(u8, s, "excit") != null) {
        out.style = "celebrating";
        out.pitch_st = 0.8;
    } else if (std.mem.indexOf(u8, s, "solemn") != null or std.mem.indexOf(u8, s, "sad") != null or std.mem.indexOf(u8, s, "grav") != null) {
        out.style = "solemn";
        out.speed = 0.88;
        out.pitch_st = -1.0;
    } else if (std.mem.indexOf(u8, s, "calm") != null or std.mem.indexOf(u8, s, "gentle") != null) {
        out.style = "welcoming";
        out.speed = 0.93;
    } else if (std.mem.indexOf(u8, s, "dramatic") != null or std.mem.indexOf(u8, s, "triumph") != null) {
        out.style = "triumphant";
    }
    if (std.mem.indexOf(u8, s, "fast") != null or std.mem.indexOf(u8, s, "quick") != null) out.speed = 1.18;
    if (std.mem.indexOf(u8, s, "slow") != null or std.mem.indexOf(u8, s, "deliberate") != null) out.speed = 0.84;
    if (std.mem.indexOf(u8, s, "deep") != null or std.mem.indexOf(u8, s, "low") != null) out.pitch_st -= 1.5;
    if (std.mem.indexOf(u8, s, "high") != null or std.mem.indexOf(u8, s, "bright") != null) out.pitch_st += 1.5;
    return out;
}

fn handleVoiceAudition(state: *AppState, req: *const http.Request, voice_id: []const u8, res: *http.Response) void {
    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

    const fmt = if (queryParam(req.target, "format")) |fv| tts.OutputFormat.parse(fv) catch .wav_s16 else .wav_s16;
    const line = switch (v.locale) {
        .de => std.fmt.allocPrint(res.gpa, "Hallo! Ich bin {s}, bereit für euer Projekt.", .{v.name}) catch return,
        .fr => std.fmt.allocPrint(res.gpa, "Bonjour! Je suis {s}, prêt pour votre projet.", .{v.name}) catch return,
        else => std.fmt.allocPrint(res.gpa, "Greetings! This is {s}, ready to voice your world.", .{v.name}) catch return,
    };

    var audio_res = state.engine.synthesize(&v, line, .{}) catch {
        writeError(res, 500, "Audition synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, audio_res.samples.len) * 1000 / @max(audio_res.sample_rate, 1)), .monotonic);

    const encoded = audio_res.encode(state.allocator, fmt) catch {
        writeError(res, 500, "Audio encode failed");
        return;
    };
    defer state.allocator.free(encoded);

    addAudioHeaders(res, &audio_res);
    res.status = 200;
    res.content_type = fmt.mimeType();
    res.writeBody(encoded) catch {};
}

fn handleVoiceExportPreset(state: *AppState, voice_id: []const u8, want_json: bool, res: *http.Response) void {
    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

    const safe_name = sanitizeFilename(res.gpa, v.id) catch "voice";
    if (want_json) {
        const json = tts.voice.pack.writeVoiceJson(state.allocator, &v) catch {
            writeError(res, 500, "Failed to serialize .voice.json");
            return;
        };
        defer state.allocator.free(json);
        if (std.fmt.allocPrint(res.gpa, "Content-Disposition: attachment; filename=\"{s}.voice.json\"", .{safe_name})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody(json) catch {};
        return;
    }

    const packed_bytes = tts.voice.pack.writeZvoice(state.allocator, &v) catch {
        writeError(res, 500, "Failed to pack .zvoice");
        return;
    };
    defer state.allocator.free(packed_bytes);
    if (std.fmt.allocPrint(res.gpa, "Content-Disposition: attachment; filename=\"{s}.zvoice\"", .{safe_name})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "application/octet-stream";
    res.writeBody(packed_bytes) catch {};
}

const openapi_spec_json: []const u8 =
    \\{"openapi":"3.0.3","info":{"title":"zig-tts API","version":"0.1.0","description":"Pure-Zig voice creation, sculpting, cloning, and hybrid TTS engine (OpenAI-compatible + Studio API)."},
    \\"paths":{
    \\"/health":{"get":{"summary":"Service health check"}},
    \\"/api/metrics":{"get":{"summary":"Runtime request, synthesis, audio duration, and uptime counters"}},
    \\"/api/aliases":{"get":{"summary":"List OpenAI voice alias mappings"}},
    \\"/v1/models":{"get":{"summary":"List available synthesis engines"}},
    \\"/v1/audio/voices":{"get":{"summary":"List built-in voices (supports ?pack, ?locale, ?q)"}},
    \\"/v1/audio/speech":{"post":{"summary":"OpenAI-compatible TTS synthesis (supports instructions, stream, inline voiceA:w+voiceB:w blending)"}},
    \\"/api/voices":{"get":{"summary":"List built-in voices (supports ?pack, ?locale, ?q)"}},
    \\"/api/voices/{id}":{"get":{"summary":"Get canonical .voice.json recipe for a voice"}},
    \\"/api/voices/{id}/audition":{"get":{"summary":"Synthesize a quick WAV audition sample for a voice"}},
    \\"/api/voices/{id}/export":{"get":{"summary":"Download a .zvoice pack or ?format=json .voice.json recipe"}},
    \\"/api/voices/{id}/similarity":{"get":{"summary":"Compute 256-dim style cosine similarity against ?with={otherId}"}},
    \\"/api/voices/{id}/similar":{"get":{"summary":"Find top-K nearest built-in voices by style cosine similarity (?limit=5)"}},
    \\"/api/voice/validate":{"post":{"summary":"Validate a .voice.json or .zvoice pack and return canonical JSON"}},
    \\"/api/phonemize":{"post":{"summary":"Pure-Zig EN/DE/FR G2P IPA transcription"}},
    \\"/api/preview":{"post":{"summary":"Synthesize from an inline .voice.json recipe"}},
    \\"/api/blend":{"post":{"summary":"SLERP-blend up to 16 voices and synthesize"}},
    \\"/api/dialogue":{"post":{"summary":"Render stereo multi-speaker dialogue (?format=wav|flac|aiff|vtt|srt)"}},
    \\"/api/clone":{"post":{"summary":"Zero-shot + few-shot clone a .zvoice from WAV/FLAC/OGG/AIFF audio"}},
    \\"/api/analyze":{"post":{"summary":"Analyze WAV/FLAC/OGG/AIFF audio for duration, RMS dBFS, peak dBFS, clipping, and silence ratio"}},
    \\"/api/export":{"post":{"summary":"Pack a .voice.json recipe into an integrity-checked .zvoice binary"}}
    \\}}
    \\
;

fn handleListAliases(res: *http.Response) void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.append(res.gpa, '{') catch return;
    for (tts.voice.presets.openai_aliases, 0..) |a, i| {
        if (i > 0) out.append(res.gpa, ',') catch return;
        const pair = std.fmt.allocPrint(res.gpa, "\"{s}\":\"{s}\"", .{ a.alias, a.target_id }) catch return;
        out.appendSlice(res.gpa, pair) catch return;
    }
    out.appendSlice(res.gpa, "}\n") catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(out.items) catch {};
}

fn handleVoiceSimilar(state: *AppState, id_a: []const u8, limit: usize, res: *http.Response) void {
    var va = resolveVoiceSpec(state, id_a) catch {
        writeError(res, 404, "Unknown source voice preset");
        return;
    };
    defer va.deinit(state.allocator);
    const sa = va.styleForLength(0) orelse {
        writeError(res, 400, "Voice has no style embedding");
        return;
    };

    const Ranked = struct { id: []const u8, name: []const u8, sim: f32 };
    var items: [tts.voice.presets.builtin_presets.len]Ranked = undefined;
    var count: usize = 0;
    for (tts.voice.presets.builtin_presets) |p| {
        if (std.ascii.eqlIgnoreCase(p.id, va.id)) continue;
        var cand = state.engine.loadPresetVoice(p.id) catch continue;
        defer cand.deinit(state.allocator);
        const sb = cand.styleForLength(0) orelse continue;
        items[count] = .{ .id = p.id, .name = p.name, .sim = tts.voice.blend.cosineSimilarity(sa, sb) };
        count += 1;
    }
    std.mem.sort(Ranked, items[0..count], {}, struct {
        fn gt(_: void, a: Ranked, b: Ranked) bool {
            return a.sim > b.sim;
        }
    }.gt);

    const n = @min(limit, count);
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.append(res.gpa, '[') catch return;
    for (items[0..n], 0..) |r, idx| {
        if (idx > 0) out.append(res.gpa, ',') catch return;
        const entry = std.fmt.allocPrint(res.gpa, "{{\"id\":\"{s}\",\"name\":\"{s}\",\"cosine_similarity\":{d:.4}}}", .{
            r.id,
            r.name,
            r.sim,
        }) catch return;
        out.appendSlice(res.gpa, entry) catch return;
    }
    out.appendSlice(res.gpa, "]\n") catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(out.items) catch {};
}

fn handleVoiceSimilarity(state: *AppState, id_a: []const u8, id_b: []const u8, res: *http.Response) void {
    var va = resolveVoiceSpec(state, id_a) catch {
        writeError(res, 404, "Unknown source voice preset");
        return;
    };
    defer va.deinit(state.allocator);
    var vb = resolveVoiceSpec(state, id_b) catch {
        writeError(res, 404, "Unknown target voice preset");
        return;
    };
    defer vb.deinit(state.allocator);
    const sim: f32 = if (va.styleForLength(0)) |sa| (if (vb.styleForLength(0)) |sb| tts.voice.blend.cosineSimilarity(sa, sb) else 0.0) else 0.0;
    const body = std.fmt.allocPrint(res.gpa, "{{\"voice_a\":\"{s}\",\"voice_b\":\"{s}\",\"cosine_similarity\":{d:.4}}}\n", .{
        va.id,
        vb.id,
        sim,
    }) catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(body) catch {};
}

fn handleAnalyzeAudio(state: *AppState, req: *const http.Request, res: *http.Response) void {
    var dec = tts.fx.master.decodeAudioBytes(state.allocator, req.body) catch {
        writeError(res, 400, "Provide a valid WAV, FLAC, OGG, or AIFF audio payload");
        return;
    };
    defer dec.deinit(state.allocator);
    const st = tts.fx.master.analyzePcm(dec.mono_pcm, dec.sample_rate);
    const body = std.fmt.allocPrint(res.gpa, "{{\"sample_rate\":{d},\"channels\":{d},\"frames\":{d},\"duration_sec\":{d:.4},\"rms_db\":{d:.2},\"peak_db\":{d:.2},\"clipped_samples\":{d},\"silence_ratio\":{d:.4}}}\n", .{
        dec.sample_rate,
        dec.channels,
        dec.mono_pcm.len,
        st.duration_sec,
        st.rms_db,
        st.peak_db,
        st.clipped_samples,
        st.silence_ratio,
    }) catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(body) catch {};
}

fn handleVoiceValidate(state: *AppState, req: *const http.Request, res: *http.Response) void {
    var v = tts.voice.pack.loadFromBytes(state.allocator, req.body) catch {
        writeError(res, 400, "Invalid .voice.json or corrupt .zvoice pack");
        return;
    };
    defer v.deinit(state.allocator);

    const canonical = tts.voice.pack.writeVoiceJson(state.allocator, &v) catch {
        writeError(res, 500, "Serialization failed");
        return;
    };
    defer state.allocator.free(canonical);
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(canonical) catch {};
}

fn writeMethodNotAllowed(res: *http.Response, allow: []const u8) void {
    if (std.fmt.allocPrint(res.gpa, "Allow: {s}", .{allow})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    writeError(res, 405, "Method not allowed");
}

fn addAudioHeaders(res: *http.Response, audio_res: *const tts.AudioResult) void {
    const st = tts.fx.master.analyzePcm(audio_res.samples, audio_res.sample_rate);
    if (std.fmt.allocPrint(res.gpa, "X-TTS-LUFS: {d:.1}", .{audio_res.lufs})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-RMS-dB: {d:.1}", .{st.rms_db})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Duration-Sec: {d:.3}", .{st.duration_sec})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-True-Peak-dB: {d:.2}", .{audio_res.true_peak_db})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-RTF: {d:.4}", .{audio_res.rtf})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Engine: {s}", .{@tagName(audio_res.engine_used)})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-Sample-Rate: {d}", .{audio_res.sample_rate})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (sanitizeHeaderValue(res.gpa, audio_res.ipa)) |safe_ipa| {
        if (std.fmt.allocPrint(res.gpa, "X-TTS-IPA: {s}", .{safe_ipa})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
    } else |_| {}
}

/// Strip CR/LF/NUL and control bytes so untrusted text can never inject HTTP response headers.
pub fn sanitizeHeaderValue(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    const limit = @min(raw.len, 512);
    for (raw[0..limit]) |c| {
        if (c == '\r' or c == '\n' or c == 0 or c < 0x20 or c == 0x7f) continue;
        try out.append(allocator, c);
    }
    return out.toOwnedSlice(allocator);
}

/// Restrict `Content-Disposition` filename stem to safe ASCII `[A-Za-z0-9._-]`.
pub fn sanitizeFilename(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (raw) |c| {
        if (std.ascii.isAlphanumeric(c) or c == '.' or c == '-' or c == '_') {
            try out.append(allocator, c);
        } else {
            try out.append(allocator, '_');
        }
        if (out.items.len >= 96) break;
    }
    if (out.items.len == 0) try out.appendSlice(allocator, "voice");
    return out.toOwnedSlice(allocator);
}

pub fn percentDecodeAlloc(allocator: std.mem.Allocator, raw: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var i: usize = 0;
    while (i < raw.len) {
        if (raw[i] == '+') {
            try out.append(allocator, ' ');
            i += 1;
        } else if (raw[i] == '%' and i + 2 < raw.len) {
            const hi = std.fmt.charToDigit(raw[i + 1], 16) catch {
                try out.append(allocator, raw[i]);
                i += 1;
                continue;
            };
            const lo = std.fmt.charToDigit(raw[i + 2], 16) catch {
                try out.append(allocator, raw[i]);
                i += 1;
                continue;
            };
            try out.append(allocator, (hi << 4) | lo);
            i += 3;
        } else {
            try out.append(allocator, raw[i]);
            i += 1;
        }
    }
    return out.toOwnedSlice(allocator);
}

fn appendJsonEscaped(out: *std.ArrayList(u8), allocator: std.mem.Allocator, s: []const u8) void {
    for (s) |c| switch (c) {
        '"' => out.appendSlice(allocator, "\\\"") catch return,
        '\\' => out.appendSlice(allocator, "\\\\") catch return,
        '\n' => out.appendSlice(allocator, "\\n") catch return,
        '\r' => out.appendSlice(allocator, "\\r") catch return,
        '\t' => out.appendSlice(allocator, "\\t") catch return,
        else => out.append(allocator, c) catch return,
    };
}

pub fn queryParam(target: []const u8, key: []const u8) ?[]const u8 {
    const q_pos = std.mem.indexOfScalar(u8, target, '?') orelse return null;
    var it = std.mem.splitScalar(u8, target[q_pos + 1 ..], '&');
    while (it.next()) |pair| {
        if (std.mem.indexOfScalar(u8, pair, '=')) |eq| {
            if (std.mem.eql(u8, pair[0..eq], key)) return pair[eq + 1 ..];
        }
    }
    return null;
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

fn writeError(res: *http.Response, status: u16, msg: []const u8) void {
    res.status = status;
    res.content_type = "application/json; charset=utf-8";
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.appendSlice(res.gpa, "{\"error\":\"") catch return;
    for (msg) |c| switch (c) {
        '"' => out.appendSlice(res.gpa, "\\\"") catch return,
        '\\' => out.appendSlice(res.gpa, "\\\\") catch return,
        '\n' => out.appendSlice(res.gpa, "\\n") catch return,
        '\r' => out.appendSlice(res.gpa, "\\r") catch return,
        else => out.append(res.gpa, c) catch return,
    };
    out.appendSlice(res.gpa, "\"}\n") catch return;
    res.writeBody(out.items) catch {};
}

pub fn parseHostIpv4(host: []const u8) ![4]u8 {
    if (std.ascii.eqlIgnoreCase(host, "localhost")) return .{ 127, 0, 0, 1 };
    var out: [4]u8 = undefined;
    var it = std.mem.splitScalar(u8, host, '.');
    for (0..4) |i| {
        const part = it.next() orelse return error.InvalidHost;
        out[i] = std.fmt.parseInt(u8, part, 10) catch return error.InvalidHost;
    }
    if (it.next() != null) return error.InvalidHost;
    return out;
}

test "parseHostIpv4, header sanitization, query params, and instructions" {
    const a = std.testing.allocator;
    try std.testing.expectEqual([4]u8{ 127, 0, 0, 1 }, try parseHostIpv4("localhost"));
    try std.testing.expectEqual([4]u8{ 127, 0, 0, 1 }, try parseHostIpv4("127.0.0.1"));
    try std.testing.expectError(error.InvalidHost, parseHostIpv4("invalid"));

    const safe_hdr = try sanitizeHeaderValue(a, "ˈsælveɪ\r\nX-Evil: 1");
    defer a.free(safe_hdr);
    try std.testing.expect(std.mem.indexOf(u8, safe_hdr, "\r") == null);
    try std.testing.expect(std.mem.indexOf(u8, safe_hdr, "\n") == null);

    const safe_fn = try sanitizeFilename(a, "foo\";evil/bar");
    defer a.free(safe_fn);
    try std.testing.expectEqualStrings("foo__evil_bar", safe_fn);

    try std.testing.expectEqualStrings("srt", queryParam("/api/dialogue?format=srt&foo=1", "format").?);
    try std.testing.expect(queryParam("/api/voices", "pack") == null);

    const decoded = try percentDecodeAlloc(a, "dark+villain%20%26%20hero");
    defer a.free(decoded);
    try std.testing.expectEqualStrings("dark villain & hero", decoded);

    const inst = parseInstructions("Speak in a slow, deep, solemn tone");
    try std.testing.expectEqualStrings("solemn", inst.style.?);
    try std.testing.expect(inst.speed < 0.9);
    try std.testing.expect(inst.pitch_st < -2.0);
}
