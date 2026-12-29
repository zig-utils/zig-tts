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
        state.* = .{ .allocator = allocator, .engine = engine, .opts = opts };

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
    res.addHeader("Access-Control-Expose-Headers: X-TTS-LUFS, X-TTS-IPA, X-TTS-Stream-Clauses, X-TTS-Clone-F0, X-TTS-Clone-Duration") catch {};

    if (req.method == .OPTIONS) {
        res.status = 204;
        return;
    }

    if (req.method == .GET and std.mem.eql(u8, path, "/health")) {
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody("{\"status\":\"ok\",\"service\":\"zig-tts\"}\n") catch {};
        return;
    }

    if (req.method == .GET and std.mem.eql(u8, path, "/api/metrics")) {
        const reqs = state.requests_total.load(.monotonic);
        const synths = state.synth_total.load(.monotonic);
        const ms = state.audio_ms_total.load(.monotonic);
        const body = std.fmt.allocPrint(res.gpa, "{{\"requests\":{d},\"syntheses\":{d},\"audio_seconds\":{d:.2}}}\n", .{
            reqs,
            synths,
            @as(f64, @floatFromInt(ms)) / 1000.0,
        }) catch return;
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody(body) catch {};
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/phonemize")) {
        handlePhonemize(state, req, res);
        return;
    }

    if (req.method == .GET and std.mem.eql(u8, path, "/") and state.opts.studio_enabled) {
        res.status = 200;
        res.content_type = "text/html; charset=utf-8";
        res.writeBody(studio_html) catch {};
        return;
    }

    if (req.method == .GET and std.mem.eql(u8, path, "/v1/models")) {
        res.status = 200;
        res.content_type = "application/json; charset=utf-8";
        res.writeBody("{\"object\":\"list\",\"data\":[{\"id\":\"kokoro-82m\",\"object\":\"model\"},{\"id\":\"vits-piper\",\"object\":\"model\"},{\"id\":\"formant-builtin\",\"object\":\"model\"}]}\n") catch {};
        return;
    }

    if (req.method == .GET and (std.mem.eql(u8, path, "/v1/audio/voices") or std.mem.eql(u8, path, "/api/voices"))) {
        handleListVoices(res);
        return;
    }

    if (req.method == .GET and std.mem.startsWith(u8, path, "/api/voices/")) {
        const rest = path["/api/voices/".len..];
        if (std.mem.endsWith(u8, rest, "/audition")) {
            const vid = rest[0 .. rest.len - "/audition".len];
            handleVoiceAudition(state, vid, res);
            return;
        }
        if (std.mem.endsWith(u8, rest, "/export")) {
            const vid = rest[0 .. rest.len - "/export".len];
            const want_json = std.mem.indexOf(u8, req.target, "format=json") != null;
            handleVoiceExportPreset(state, vid, want_json, res);
            return;
        }
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/v1/audio/speech")) {
        handleOpenAiSpeech(state, req, res);
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/preview")) {
        handleStudioPreview(state, req, res);
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/export")) {
        handleStudioExport(state, req, res);
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/clone")) {
        handleStudioClone(state, req, res);
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/blend")) {
        handleStudioBlend(state, req, res);
        return;
    }

    if (req.method == .POST and std.mem.eql(u8, path, "/api/dialogue")) {
        handleDialogue(state, req, res);
        return;
    }

    writeError(res, 404, "Not found");
}

fn handleListVoices(res: *http.Response) void {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.append(res.gpa, '[') catch return;
    for (tts.voice.presets.builtin_presets, 0..) |p, i| {
        if (i > 0) out.append(res.gpa, ',') catch return;
        out.appendSlice(res.gpa, p.json) catch return;
    }
    out.append(res.gpa, ']') catch return;
    res.status = 200;
    res.content_type = "application/json; charset=utf-8";
    res.writeBody(out.items) catch {};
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
                const w = std.fmt.parseFloat(f32, trimmed[col + 1 ..]) catch 1.0;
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
    var g2p = tts.g2p.frontend.phonemize(state.allocator, text_v.string, .{
        .locale = loc,
        .secondary_lexicon = &state.engine.global_lexicon,
    }) catch {
        writeError(res, 500, "Phonemization failed");
        return;
    };
    defer g2p.deinit(state.allocator);

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(res.gpa);
    out.appendSlice(res.gpa, "{\"locale\":\"") catch return;
    out.appendSlice(res.gpa, loc.code()) catch return;
    out.appendSlice(res.gpa, "\",\"ipa\":\"") catch return;
    for (g2p.full_ipa) |c| switch (c) {
        '"' => out.appendSlice(res.gpa, "\\\"") catch return,
        '\\' => out.appendSlice(res.gpa, "\\\\") catch return,
        else => out.append(res.gpa, c) catch return,
    };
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
        writeError(res, 400, "Unsupported response_format (supported: wav, flac, adpcm, pcm)");
        return;
    };
    var speed: f32 = if (obj.get("speed")) |sv| switch (sv) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => 0.0,
    } else 0.0;
    var style: ?[]const u8 = if (obj.get("style")) |sv| (if (sv == .string) sv.string else null) else null;
    var pitch_st: f32 = 0.0;
    if (obj.get("instructions")) |iv| {
        if (iv == .string and iv.string.len > 0) {
            const parsed_inst = parseInstructions(iv.string);
            if (style == null) style = parsed_inst.style;
            if (speed == 0.0 and parsed_inst.speed > 0.0) speed = parsed_inst.speed;
            pitch_st += parsed_inst.pitch_st;
        }
    }
    const want_stream = if (obj.get("stream")) |sv| (sv == .bool and sv.bool) else false;

    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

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
        _ = state.engine.synthesizeStream(&v, input_v.string, .{ .speed = speed, .style = style, .pitch_semitones = pitch_st }, @ptrCast(&sc), StreamCollector.onChunk) catch {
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
        if (std.fmt.allocPrint(res.gpa, "X-TTS-Stream-Clauses: {d}", .{sc.clauses})) |hdr| {
            res.addHeader(hdr) catch {};
        } else |_| {}
        res.status = 200;
        res.content_type = fmt.mimeType();
        res.writeBody(encoded) catch {};
        return;
    }

    var audio_res = state.engine.synthesize(&v, input_v.string, .{ .speed = speed, .style = style, .pitch_semitones = pitch_st }) catch {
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

    var audio_res = state.engine.synthesize(&v, text_v.string, .{}) catch {
        writeError(res, 500, "Synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);

    const wav = audio_res.encode(state.allocator, .wav_s16) catch {
        writeError(res, 500, "WAV encode failed");
        return;
    };
    defer state.allocator.free(wav);

    if (std.fmt.allocPrint(res.gpa, "X-TTS-LUFS: {d:.1}", .{audio_res.lufs})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-IPA: {s}", .{audio_res.ipa})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}

    res.status = 200;
    res.content_type = "audio/wav";
    res.writeBody(wav) catch {};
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
    var cloned = tts.voice.clone.cloneFromAudioBytes(state.allocator, req.body, .{
        .name = "Studio Cloned Voice",
        .id = "custom.studio_clone",
        .refine_steps = 15,
    }) catch {
        writeError(res, 400, "Provide a valid WAV recording (>= 1s of speech)");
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
        if (w <= 0.0) continue;
        comps[count] = .{ .voice_id = vid.string, .weight = w };
        count += 1;
    }
    if (count == 0) {
        writeError(res, 400, "At least one blend entry must have positive weight");
        return;
    }
    const name = if (obj.get("name")) |nv| (if (nv == .string) nv.string else "studio_blend") else "studio_blend";
    var v = state.engine.blendVoices(name, comps[0..count], .{}, .{}, .{}) catch {
        writeError(res, 400, "Blend failed");
        return;
    };
    defer v.deinit(state.allocator);

    var audio_res = state.engine.synthesize(&v, text_v.string, .{}) catch {
        writeError(res, 500, "Synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);

    const wav = audio_res.encode(state.allocator, .wav_s16) catch {
        writeError(res, 500, "WAV encode failed");
        return;
    };
    defer state.allocator.free(wav);

    if (std.fmt.allocPrint(res.gpa, "X-TTS-LUFS: {d:.1}", .{audio_res.lufs})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-IPA: {s}", .{audio_res.ipa})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "audio/wav";
    res.writeBody(wav) catch {};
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

    const wav = rendered.encodeWav(state.allocator) catch {
        writeError(res, 500, "WAV encode failed");
        return;
    };
    defer state.allocator.free(wav);

    const frames = rendered.samples.len / @max(@as(usize, rendered.channels), 1);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, frames) * 1000 / @max(rendered.sample_rate, 1)), .monotonic);

    if (std.fmt.allocPrint(res.gpa, "X-TTS-Dialogue-Turns: {d}", .{rendered.timings.len})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "audio/wav";
    res.writeBody(wav) catch {};
}

const InstructionOverrides = struct {
    style: ?[]const u8 = null,
    speed: f32 = 0.0,
    pitch_st: f32 = 0.0,
};

fn parseInstructions(text: []const u8) InstructionOverrides {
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
    } else if (std.mem.indexOf(u8, s, "command") != null or std.mem.indexOf(u8, s, "authorit") != null) {
        out.style = "commanding";
    } else if (std.mem.indexOf(u8, s, "cheer") != null or std.mem.indexOf(u8, s, "celebrat") != null or std.mem.indexOf(u8, s, "excit") != null) {
        out.style = "celebrating";
        out.pitch_st = 0.8;
    } else if (std.mem.indexOf(u8, s, "solemn") != null or std.mem.indexOf(u8, s, "sad") != null or std.mem.indexOf(u8, s, "grav") != null) {
        out.style = "solemn";
        out.speed = 0.88;
        out.pitch_st = -1.0;
    }
    if (std.mem.indexOf(u8, s, "fast") != null or std.mem.indexOf(u8, s, "quick") != null) out.speed = 1.18;
    if (std.mem.indexOf(u8, s, "slow") != null or std.mem.indexOf(u8, s, "deliberate") != null) out.speed = 0.84;
    if (std.mem.indexOf(u8, s, "deep") != null or std.mem.indexOf(u8, s, "low") != null) out.pitch_st -= 1.5;
    if (std.mem.indexOf(u8, s, "high") != null or std.mem.indexOf(u8, s, "bright") != null) out.pitch_st += 1.5;
    return out;
}

fn handleVoiceAudition(state: *AppState, voice_id: []const u8, res: *http.Response) void {
    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

    const line = switch (v.locale) {
        .de => std.fmt.allocPrint(res.gpa, "Hallo! Ich bin {s}, bereit fuer euer Projekt.", .{v.name}) catch return,
        .fr => std.fmt.allocPrint(res.gpa, "Bonjour! Je suis {s}, pret pour votre projet.", .{v.name}) catch return,
        else => std.fmt.allocPrint(res.gpa, "Greetings! This is {s}, ready to voice your world.", .{v.name}) catch return,
    };

    var audio_res = state.engine.synthesize(&v, line, .{}) catch {
        writeError(res, 500, "Audition synthesis failed");
        return;
    };
    defer audio_res.deinit(state.allocator);
    _ = state.synth_total.fetchAdd(1, .monotonic);
    _ = state.audio_ms_total.fetchAdd(@intCast(@as(u64, audio_res.samples.len) * 1000 / @max(audio_res.sample_rate, 1)), .monotonic);

    const wav = audio_res.encode(state.allocator, .wav_s16) catch {
        writeError(res, 500, "WAV encode failed");
        return;
    };
    defer state.allocator.free(wav);

    if (std.fmt.allocPrint(res.gpa, "X-TTS-LUFS: {d:.1}", .{audio_res.lufs})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    if (std.fmt.allocPrint(res.gpa, "X-TTS-IPA: {s}", .{audio_res.ipa})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "audio/wav";
    res.writeBody(wav) catch {};
}

fn handleVoiceExportPreset(state: *AppState, voice_id: []const u8, want_json: bool, res: *http.Response) void {
    var v = resolveVoiceSpec(state, voice_id) catch {
        writeError(res, 404, "Unknown voice preset");
        return;
    };
    defer v.deinit(state.allocator);

    if (want_json) {
        const json = tts.voice.pack.writeVoiceJson(state.allocator, &v) catch {
            writeError(res, 500, "Failed to serialize .voice.json");
            return;
        };
        defer state.allocator.free(json);
        if (std.fmt.allocPrint(res.gpa, "Content-Disposition: attachment; filename=\"{s}.voice.json\"", .{v.id})) |hdr| {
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
    if (std.fmt.allocPrint(res.gpa, "Content-Disposition: attachment; filename=\"{s}.zvoice\"", .{v.id})) |hdr| {
        res.addHeader(hdr) catch {};
    } else |_| {}
    res.status = 200;
    res.content_type = "application/octet-stream";
    res.writeBody(packed_bytes) catch {};
}

fn writeError(res: *http.Response, status: u16, msg: []const u8) void {
    res.status = status;
    res.content_type = "application/json; charset=utf-8";
    const body = std.fmt.allocPrint(res.gpa, "{{\"error\":\"{s}\"}}\n", .{msg}) catch return;
    res.writeBody(body) catch {};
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

test "parseHostIpv4 parses localhost and IPv4" {
    try std.testing.expectEqual([4]u8{ 127, 0, 0, 1 }, try parseHostIpv4("localhost"));
    try std.testing.expectEqual([4]u8{ 127, 0, 0, 1 }, try parseHostIpv4("127.0.0.1"));
    try std.testing.expectError(error.InvalidHost, parseHostIpv4("invalid"));
}
