//! Versioned C99 ABI for `zig-tts` (`ztts_*_v1`) with thread-local `ztts_last_error_v1()`.
const std = @import("std");
const tts = @import("tts");

pub const Status = enum(c_int) {
    ok = 0,
    invalid_argument = 1,
    io_error = 2,
    invalid_model = 3,
    invalid_voice = 4,
    invalid_audio = 5,
    text_too_large = 6,
    out_of_memory = 7,
    unsupported = 8,
    synthesis_failed = 9,
};

pub const EngineOptions = extern struct {
    size: u32,
    threads: u32,
    allow_fallback: u8,
    _pad: [3]u8,
};

pub const BlendEntry = extern struct {
    voice_id: ?[*:0]const u8,
    weight: f32,
    prosody_weight: f32,
};

pub const VoiceTraits = extern struct {
    size: u32,
    age: f32,
    depth: f32,
    warmth: f32,
    rasp: f32,
    breathiness: f32,
    expressiveness: f32,
    speaking_rate: f32,
    pitch_semitones: f32,
    formant_shift: f32,
};

pub const SynthOptions = extern struct {
    size: u32,
    engine: u32,
    locale: ?[*:0]const u8,
    style: ?[*:0]const u8,
    speed: f32,
    pitch_semitones: f32,
    sample_rate: u32,
    _pad0: u32,
    seed: u64,
    apply_fx: u8,
    strict_markup: u8,
    _pad1: [6]u8,
};

pub const AudioStats = extern struct {
    size: u32,
    rms_db: f32,
    peak_db: f32,
    silence_ratio: f32,
    duration_sec: f64,
    clipped_samples: usize,
};

pub const EngineHandle = struct {
    engine: tts.TtsEngine,
};

pub const VoiceHandle = struct {
    voice: tts.Voice,
};

pub const AudioHandle = struct {
    result: tts.AudioResult,
    ipa_z: [:0]u8,
};

threadlocal var last_err_buf: [256]u8 = @splat(0);

fn setLastError(msg: []const u8) void {
    const n = @min(msg.len, last_err_buf.len - 1);
    @memcpy(last_err_buf[0..n], msg[0..n]);
    last_err_buf[n] = 0;
}

fn cAlloc() std.mem.Allocator {
    return std.heap.smp_allocator;
}

export fn ztts_version_v1() u32 {
    const v = tts.version;
    return @intCast(v.major * 10_000 + v.minor * 100 + v.patch);
}

export fn ztts_last_error_v1() [*:0]const u8 {
    return @ptrCast(&last_err_buf);
}

export fn ztts_preset_count_v1() usize {
    return tts.voice.presets.builtin_presets.len;
}

export fn ztts_preset_id_v1(index: usize) ?[*:0]const u8 {
    if (index >= tts.voice.presets.builtin_presets.len) return null;
    return tts.voice.presets.builtin_presets[index].id.ptr;
}

export fn ztts_resolve_alias_v1(voice_id: ?[*:0]const u8) ?[*:0]const u8 {
    const vid = voice_id orelse return null;
    const s = std.mem.span(vid);
    for (tts.voice.presets.openai_aliases) |a| {
        if (std.ascii.eqlIgnoreCase(s, a.alias)) return a.target_id.ptr;
    }
    return vid;
}

export fn ztts_strip_markup_v1(text: ?[*]const u8, text_len: usize, out_clean: ?*?[*]u8, out_len: ?*usize) Status {
    const tp = text orelse return .invalid_argument;
    const oc = out_clean orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    oc.* = null;
    ol.* = 0;
    const clean = tts.g2p.markup.stripMarkup(cAlloc(), tp[0..text_len]) catch |err| {
        setLastError(@errorName(err));
        return .out_of_memory;
    };
    oc.* = clean.ptr;
    ol.* = clean.len;
    return .ok;
}

export fn ztts_analyze_pcm_v1(pcm: ?[*]const f32, sample_count: usize, sample_rate: u32, out_stats: ?*AudioStats) Status {
    const pp = pcm orelse return .invalid_argument;
    const os = out_stats orelse return .invalid_argument;
    if (os.size < @sizeOf(AudioStats) or sample_rate == 0) return .invalid_argument;
    const st = tts.fx.master.analyzePcm(pp[0..sample_count], sample_rate);
    os.rms_db = st.rms_db;
    os.peak_db = st.peak_db;
    os.silence_ratio = st.silence_ratio;
    os.duration_sec = st.duration_sec;
    os.clipped_samples = st.clipped_samples;
    return .ok;
}

export fn ztts_engine_create_v1(opts: ?*const EngineOptions, out: ?*?*EngineHandle) Status {
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    var eo = tts.EngineOptions{};
    if (opts) |o| {
        if (o.size < @sizeOf(EngineOptions)) return .invalid_argument;
        if (o.threads > 0) eo.threads = o.threads;
        eo.allow_fallback = (o.allow_fallback != 0);
    }
    const h = cAlloc().create(EngineHandle) catch return .out_of_memory;
    h.engine = tts.TtsEngine.init(cAlloc(), eo) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .synthesis_failed;
    };
    dst.* = h;
    return .ok;
}

export fn ztts_engine_destroy_v1(engine: ?*EngineHandle) void {
    const h = engine orelse return;
    h.engine.deinit();
    cAlloc().destroy(h);
}

export fn ztts_engine_has_kokoro_v1(engine: ?*const EngineHandle) bool {
    const h = engine orelse return false;
    return h.engine.hasKokoro();
}

export fn ztts_engine_has_vits_v1(engine: ?*const EngineHandle) bool {
    const h = engine orelse return false;
    return h.engine.hasVits();
}

export fn ztts_engine_load_kokoro_bytes_v1(engine: ?*EngineHandle, bytes: ?[*]const u8, len: usize) Status {
    const eh = engine orelse return .invalid_argument;
    const bp = bytes orelse return .invalid_argument;
    if (len == 0) return .invalid_argument;
    eh.engine.loadKokoroBytes(bp[0..len]) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            else => .invalid_model,
        };
    };
    return .ok;
}

export fn ztts_engine_load_vits_bytes_v1(engine: ?*EngineHandle, bytes: ?[*]const u8, len: usize) Status {
    const eh = engine orelse return .invalid_argument;
    const bp = bytes orelse return .invalid_argument;
    if (len == 0) return .invalid_argument;
    eh.engine.loadVitsBytes(bp[0..len]) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            else => .invalid_model,
        };
    };
    return .ok;
}

export fn ztts_engine_add_lexicon_v1(
    engine: ?*EngineHandle,
    locale: ?[*:0]const u8,
    word: ?[*:0]const u8,
    ipa: ?[*:0]const u8,
) Status {
    const eh = engine orelse return .invalid_argument;
    const wp = word orelse return .invalid_argument;
    const ip = ipa orelse return .invalid_argument;
    const loc = if (locale) |lp| tts.Locale.parse(std.mem.span(lp)) else tts.Locale.en;
    const w_s = std.mem.span(wp);
    const i_s = std.mem.span(ip);
    if (w_s.len == 0 or i_s.len == 0) return .invalid_argument;
    eh.engine.addLexiconEntry(loc, w_s, i_s) catch |err| {
        setLastError(@errorName(err));
        return .out_of_memory;
    };
    return .ok;
}

export fn ztts_engine_load_lexicon_json_v1(
    engine: ?*EngineHandle,
    json_bytes: ?[*]const u8,
    json_len: usize,
    default_locale: ?[*:0]const u8,
) Status {
    const eh = engine orelse return .invalid_argument;
    const jp = json_bytes orelse return .invalid_argument;
    if (json_len == 0) return .invalid_argument;
    const loc = if (default_locale) |lp| tts.Locale.parse(std.mem.span(lp)) else tts.Locale.en;
    eh.engine.loadLexiconJson(jp[0..json_len], loc) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            else => .invalid_argument,
        };
    };
    return .ok;
}

export fn ztts_analyze_audio_bytes_v1(
    audio_bytes: ?[*]const u8,
    audio_len: usize,
    out_stats: ?*AudioStats,
) Status {
    const ap = audio_bytes orelse return .invalid_argument;
    const os = out_stats orelse return .invalid_argument;
    if (audio_len == 0) return .invalid_argument;
    if (os.size != 0 and os.size < @sizeOf(AudioStats)) return .invalid_argument;
    var dec = tts.fx.master.decodeAudioBytes(cAlloc(), ap[0..audio_len]) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.UnsupportedFormat => .unsupported,
            error.OutOfMemory => .out_of_memory,
            else => .invalid_audio,
        };
    };
    defer dec.deinit(cAlloc());
    const st = tts.fx.master.analyzePcm(dec.mono_pcm, dec.sample_rate);
    os.* = .{
        .size = @sizeOf(AudioStats),
        .rms_db = st.rms_db,
        .peak_db = st.peak_db,
        .silence_ratio = st.silence_ratio,
        .duration_sec = st.duration_sec,
        .clipped_samples = st.clipped_samples,
    };
    return .ok;
}

export fn ztts_voice_load_preset_v1(engine: ?*EngineHandle, preset_id: ?[*:0]const u8, out: ?*?*VoiceHandle) Status {
    const eh = engine orelse return .invalid_argument;
    const pid = preset_id orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    const id_s = std.mem.span(pid);
    const h = cAlloc().create(VoiceHandle) catch return .out_of_memory;
    h.voice = eh.engine.loadPresetVoice(id_s) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .invalid_voice;
    };
    dst.* = h;
    return .ok;
}

export fn ztts_voice_load_bytes_v1(engine: ?*EngineHandle, bytes: ?[*]const u8, len: usize, out: ?*?*VoiceHandle) Status {
    const eh = engine orelse return .invalid_argument;
    const ptr = bytes orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    if (len == 0) return .invalid_argument;
    const h = cAlloc().create(VoiceHandle) catch return .out_of_memory;
    h.voice = eh.engine.loadVoiceBytes(ptr[0..len]) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .invalid_voice;
    };
    dst.* = h;
    return .ok;
}

export fn ztts_voice_blend_v1(
    engine: ?*EngineHandle,
    name: ?[*:0]const u8,
    entries: ?[*]const BlendEntry,
    entry_count: usize,
    traits: ?*const VoiceTraits,
    out: ?*?*VoiceHandle,
) Status {
    const eh = engine orelse return .invalid_argument;
    const ep = entries orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    if (entry_count == 0 or entry_count > 16) return .invalid_argument;

    var comps: [16]tts.voice.Voice.BlendComponent = undefined;
    for (0..entry_count) |i| {
        const vid = ep[i].voice_id orelse return .invalid_argument;
        comps[i] = .{
            .voice_id = std.mem.span(vid),
            .weight = ep[i].weight,
            .prosody_weight = ep[i].prosody_weight,
        };
    }

    var vt = tts.voice.Voice.Traits{};
    var vp = tts.voice.Voice.Prosody{};
    if (traits) |t| {
        if (t.size < @sizeOf(VoiceTraits)) return .invalid_argument;
        vt = .{
            .age = finiteClamp(t.age, -1.0, 1.0, 0.0),
            .depth = finiteClamp(t.depth, -1.0, 1.0, 0.0),
            .warmth = finiteClamp(t.warmth, -1.0, 1.0, 0.0),
            .rasp = finiteClamp(t.rasp, 0.0, 1.0, 0.0),
            .breathiness = finiteClamp(t.breathiness, 0.0, 1.0, 0.0),
            .expressiveness = if (std.math.isFinite(t.expressiveness) and t.expressiveness > 0.0) std.math.clamp(t.expressiveness, 0.0, 2.5) else 1.0,
        };
        vp = .{
            .speaking_rate = if (std.math.isFinite(t.speaking_rate) and t.speaking_rate > 0.0) std.math.clamp(t.speaking_rate, 0.4, 2.5) else 1.0,
            .pitch_semitones = finiteClamp(t.pitch_semitones, -12.0, 12.0, 0.0),
            .formant_shift = if (std.math.isFinite(t.formant_shift) and t.formant_shift > 0.0) std.math.clamp(t.formant_shift, 0.65, 1.55) else 1.0,
        };
    }

    const vname = if (name) |n| std.mem.span(n) else "blended";
    const h = cAlloc().create(VoiceHandle) catch return .out_of_memory;
    h.voice = eh.engine.blendVoices(vname, comps[0..entry_count], vt, vp, .{}) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .invalid_voice;
    };
    dst.* = h;
    return .ok;
}

export fn ztts_voice_clone_pcm_v1(
    engine: ?*EngineHandle,
    name: ?[*:0]const u8,
    pcm: ?[*]const f32,
    sample_count: usize,
    sample_rate: u32,
    refine_steps: u32,
    out: ?*?*VoiceHandle,
) Status {
    const eh = engine orelse return .invalid_argument;
    const pp = pcm orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    if (sample_count == 0 or sample_rate < 8000) return .invalid_argument;

    const vname = if (name) |n| std.mem.span(n) else "cloned";
    const h = cAlloc().create(VoiceHandle) catch return .out_of_memory;
    h.voice = eh.engine.cloneFromPcm(pp[0..sample_count], sample_rate, .{
        .name = vname,
        .id = vname,
        .refine_steps = refine_steps,
    }) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .invalid_audio;
    };
    dst.* = h;
    return .ok;
}

export fn ztts_voice_clone_bytes_v1(
    engine: ?*EngineHandle,
    name: ?[*:0]const u8,
    audio_bytes: ?[*]const u8,
    audio_len: usize,
    refine_steps: u32,
    out: ?*?*VoiceHandle,
) Status {
    _ = engine orelse return .invalid_argument;
    const ap = audio_bytes orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    if (audio_len == 0) return .invalid_argument;

    const vname = if (name) |n| std.mem.span(n) else "cloned";
    const h = cAlloc().create(VoiceHandle) catch return .out_of_memory;
    const res = tts.voice.clone.cloneFromAudioBytes(cAlloc(), ap[0..audio_len], .{
        .name = vname,
        .id = vname,
        .refine_steps = refine_steps,
    }) catch |err| {
        cAlloc().destroy(h);
        setLastError(@errorName(err));
        return .invalid_audio;
    };
    h.voice = res.voice;
    dst.* = h;
    return .ok;
}

export fn ztts_phonemize_v1(
    engine: ?*EngineHandle,
    text: ?[*]const u8,
    text_len: usize,
    locale: ?[*:0]const u8,
    out_ipa: ?*?[*]u8,
    out_len: ?*usize,
) Status {
    const eh = engine orelse return .invalid_argument;
    const tp = text orelse return .invalid_argument;
    const oi = out_ipa orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    oi.* = null;
    ol.* = 0;
    if (text_len == 0) return .invalid_argument;

    const loc = if (locale) |l| tts.Locale.parse(std.mem.span(l)) else .en;
    var g2p = tts.g2p.frontend.phonemize(cAlloc(), tp[0..text_len], .{
        .locale = loc,
        .secondary_lexicon = &eh.engine.global_lexicon,
    }) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.TextTooLarge => .text_too_large,
            error.OutOfMemory => .out_of_memory,
            else => .synthesis_failed,
        };
    };
    defer g2p.deinit(cAlloc());

    const duped = cAlloc().dupe(u8, g2p.full_ipa) catch return .out_of_memory;
    oi.* = duped.ptr;
    ol.* = duped.len;
    return .ok;
}

export fn ztts_render_dialogue_v1(
    engine: ?*EngineHandle,
    script_json: ?[*]const u8,
    json_len: usize,
    out_wav: ?*?[*]u8,
    out_wav_len: ?*usize,
    out_vtt: ?*?[*]u8,
    out_vtt_len: ?*usize,
) Status {
    const eh = engine orelse return .invalid_argument;
    const jp = script_json orelse return .invalid_argument;
    const ow = out_wav orelse return .invalid_argument;
    const owl = out_wav_len orelse return .invalid_argument;
    ow.* = null;
    owl.* = 0;
    if (out_vtt) |ov| ov.* = null;
    if (out_vtt_len) |ovl| ovl.* = 0;
    if (json_len == 0) return .invalid_argument;

    var script = tts.batch.Dialogue.parseScriptJson(cAlloc(), jp[0..json_len]) catch |err| {
        setLastError(@errorName(err));
        return .invalid_argument;
    };
    defer script.deinit(cAlloc());

    var res = tts.batch.Dialogue.renderDialogue(cAlloc(), &eh.engine, &script, .auto) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            else => .synthesis_failed,
        };
    };
    defer res.deinit(cAlloc());

    const wav = res.encodeWav(cAlloc()) catch |err| {
        setLastError(@errorName(err));
        return .synthesis_failed;
    };
    errdefer cAlloc().free(wav);

    if (out_vtt != null and out_vtt_len != null) {
        const vtt = res.renderWebVtt(cAlloc()) catch |err| {
            setLastError(@errorName(err));
            return .synthesis_failed;
        };
        out_vtt.?.* = vtt.ptr;
        out_vtt_len.?.* = vtt.len;
    }

    ow.* = wav.ptr;
    owl.* = wav.len;
    return .ok;
}

export fn ztts_render_dialogue_srt_v1(
    engine: ?*EngineHandle,
    script_json: ?[*]const u8,
    json_len: usize,
    out_wav: ?*?[*]u8,
    out_wav_len: ?*usize,
    out_srt: ?*?[*]u8,
    out_srt_len: ?*usize,
) Status {
    const eh = engine orelse return .invalid_argument;
    const jp = script_json orelse return .invalid_argument;
    const ow = out_wav orelse return .invalid_argument;
    const owl = out_wav_len orelse return .invalid_argument;
    ow.* = null;
    owl.* = 0;
    if (out_srt) |os| os.* = null;
    if (out_srt_len) |osl| osl.* = 0;
    if (json_len == 0) return .invalid_argument;

    var script = tts.batch.Dialogue.parseScriptJson(cAlloc(), jp[0..json_len]) catch |err| {
        setLastError(@errorName(err));
        return .invalid_argument;
    };
    defer script.deinit(cAlloc());

    var res = tts.batch.Dialogue.renderDialogue(cAlloc(), &eh.engine, &script, .auto) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.OutOfMemory => .out_of_memory,
            else => .synthesis_failed,
        };
    };
    defer res.deinit(cAlloc());

    const wav = res.encodeWav(cAlloc()) catch |err| {
        setLastError(@errorName(err));
        return .synthesis_failed;
    };
    errdefer cAlloc().free(wav);

    if (out_srt != null and out_srt_len != null) {
        const srt = res.renderSrt(cAlloc()) catch |err| {
            setLastError(@errorName(err));
            return .synthesis_failed;
        };
        out_srt.?.* = srt.ptr;
        out_srt_len.?.* = srt.len;
    }

    ow.* = wav.ptr;
    owl.* = wav.len;
    return .ok;
}

export fn ztts_voice_to_json_v1(voice: ?*const VoiceHandle, out_json: ?*?[*]u8, out_len: ?*usize) Status {
    const vh = voice orelse return .invalid_argument;
    const oj = out_json orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    oj.* = null;
    ol.* = 0;
    const data = tts.voice.pack.writeVoiceJson(cAlloc(), &vh.voice) catch |err| {
        setLastError(@errorName(err));
        return .out_of_memory;
    };
    oj.* = data.ptr;
    ol.* = data.len;
    return .ok;
}

export fn ztts_voice_pack_v1(voice: ?*const VoiceHandle, out_bytes: ?*?[*]u8, out_len: ?*usize) Status {
    const vh = voice orelse return .invalid_argument;
    const ob = out_bytes orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    ob.* = null;
    ol.* = 0;
    const data = tts.voice.pack.writeZvoice(cAlloc(), &vh.voice) catch |err| {
        setLastError(@errorName(err));
        return .out_of_memory;
    };
    ob.* = data.ptr;
    ol.* = data.len;
    return .ok;
}

export fn ztts_voice_similarity_v1(voice_a: ?*const VoiceHandle, voice_b: ?*const VoiceHandle) f32 {
    const va = voice_a orelse return 0.0;
    const vb = voice_b orelse return 0.0;
    const sa = va.voice.styleForLength(0) orelse return 0.0;
    const sb = vb.voice.styleForLength(0) orelse return 0.0;
    return tts.voice.blend.cosineSimilarity(sa, sb);
}

export fn ztts_voice_style_count_v1(voice: ?*const VoiceHandle) usize {
    const vh = voice orelse return 0;
    return vh.voice.styles.len;
}

export fn ztts_voice_style_name_v1(
    voice: ?*const VoiceHandle,
    index: usize,
    out_name: ?*?[*]u8,
    out_len: ?*usize,
) Status {
    const vh = voice orelse return .invalid_argument;
    const on = out_name orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    on.* = null;
    ol.* = 0;
    if (index >= vh.voice.styles.len) return .invalid_argument;
    const dup = cAlloc().dupe(u8, vh.voice.styles[index].name) catch return .out_of_memory;
    on.* = dup.ptr;
    ol.* = dup.len;
    return .ok;
}

export fn ztts_voice_id_v1(voice: ?*const VoiceHandle, out_id: ?*?[*]u8, out_len: ?*usize) Status {
    const vh = voice orelse return .invalid_argument;
    const oi = out_id orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    oi.* = null;
    ol.* = 0;
    const dup = cAlloc().dupe(u8, vh.voice.id) catch return .out_of_memory;
    oi.* = dup.ptr;
    ol.* = dup.len;
    return .ok;
}

export fn ztts_voice_name_v1(voice: ?*const VoiceHandle, out_name: ?*?[*]u8, out_len: ?*usize) Status {
    const vh = voice orelse return .invalid_argument;
    const on = out_name orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    on.* = null;
    ol.* = 0;
    const dup = cAlloc().dupe(u8, vh.voice.name) catch return .out_of_memory;
    on.* = dup.ptr;
    ol.* = dup.len;
    return .ok;
}

export fn ztts_voice_locale_v1(voice: ?*const VoiceHandle) [*:0]const u8 {
    const vh = voice orelse return "en";
    return switch (vh.voice.locale) {
        .en => "en",
        .de => "de",
        .fr => "fr",
    };
}

export fn ztts_voice_destroy_v1(voice: ?*VoiceHandle) void {
    const vh = voice orelse return;
    vh.voice.deinit(cAlloc());
    cAlloc().destroy(vh);
}

fn finiteClamp(val: f32, lo: f32, hi: f32, default: f32) f32 {
    return if (std.math.isFinite(val)) std.math.clamp(val, lo, hi) else default;
}

fn parseSynthOptions(opts: ?*const SynthOptions) ?tts.SynthOptions {
    var so = tts.SynthOptions{};
    if (opts) |o| {
        if (o.size < @sizeOf(SynthOptions)) return null;
        so.engine = switch (o.engine) {
            1 => .kokoro,
            2 => .vits,
            3 => .formant,
            else => .auto,
        };
        if (o.locale) |l| so.locale = tts.Locale.parse(std.mem.span(l));
        if (o.style) |s| so.style = std.mem.span(s);
        so.speed = if (std.math.isFinite(o.speed) and o.speed > 0.0) std.math.clamp(o.speed, 0.4, 2.5) else 0.0;
        so.pitch_semitones = finiteClamp(o.pitch_semitones, -12.0, 12.0, 0.0);
        so.sample_rate = o.sample_rate;
        if (o.seed != 0) so.seed = o.seed;
        so.apply_fx = (o.apply_fx != 0);
        so.strict_markup = (o.strict_markup != 0);
    }
    return so;
}

export fn ztts_synthesize_v1(
    engine: ?*EngineHandle,
    voice: ?*const VoiceHandle,
    text: ?[*]const u8,
    text_len: usize,
    opts: ?*const SynthOptions,
    out: ?*?*AudioHandle,
) Status {
    const eh = engine orelse return .invalid_argument;
    const vh = voice orelse return .invalid_argument;
    const tp = text orelse return .invalid_argument;
    const dst = out orelse return .invalid_argument;
    dst.* = null;
    if (text_len == 0) return .invalid_argument;

    const so = parseSynthOptions(opts) orelse return .invalid_argument;

    const res = eh.engine.synthesize(&vh.voice, tp[0..text_len], so) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.InvalidArgument => .invalid_argument,
            error.TextTooLarge => .text_too_large,
            error.OutOfMemory => .out_of_memory,
            else => .synthesis_failed,
        };
    };
    const ipa_z = cAlloc().allocSentinel(u8, res.ipa.len, 0) catch {
        var r_mut = res;
        r_mut.deinit(cAlloc());
        return .out_of_memory;
    };
    @memcpy(ipa_z, res.ipa);
    const h = cAlloc().create(AudioHandle) catch {
        cAlloc().free(ipa_z);
        var r_mut = res;
        r_mut.deinit(cAlloc());
        return .out_of_memory;
    };
    h.* = .{ .result = res, .ipa_z = ipa_z };
    dst.* = h;
    return .ok;
}

export fn ztts_audio_samples_v1(audio: ?*const AudioHandle, out_len: ?*usize) ?[*]const f32 {
    const ah = audio orelse return null;
    if (out_len) |ol| ol.* = ah.result.samples.len;
    return ah.result.samples.ptr;
}

export fn ztts_audio_sample_rate_v1(audio: ?*const AudioHandle) u32 {
    const ah = audio orelse return 0;
    return ah.result.sample_rate;
}

export fn ztts_audio_ipa_v1(audio: ?*const AudioHandle) [*:0]const u8 {
    const ah = audio orelse return "";
    return ah.ipa_z.ptr;
}

export fn ztts_audio_lufs_v1(audio: ?*const AudioHandle) f32 {
    const ah = audio orelse return -70.0;
    return ah.result.lufs;
}

export fn ztts_audio_true_peak_db_v1(audio: ?*const AudioHandle) f32 {
    const ah = audio orelse return -100.0;
    return ah.result.true_peak_db;
}

export fn ztts_audio_rtf_v1(audio: ?*const AudioHandle) f64 {
    const ah = audio orelse return 0.0;
    return ah.result.rtf;
}

export fn ztts_audio_engine_v1(audio: ?*const AudioHandle) u32 {
    const ah = audio orelse return 0;
    return switch (ah.result.engine_used) {
        .auto => 0,
        .kokoro => 1,
        .vits => 2,
        .formant => 3,
    };
}

export fn ztts_audio_encode_v1(audio: ?*const AudioHandle, format: u32, out_bytes: ?*?[*]u8, out_len: ?*usize) Status {
    const ah = audio orelse return .invalid_argument;
    const ob = out_bytes orelse return .invalid_argument;
    const ol = out_len orelse return .invalid_argument;
    ob.* = null;
    ol.* = 0;

    const fmt: tts.OutputFormat = switch (format) {
        0 => .wav_s16,
        1 => .wav_f32,
        2 => .flac,
        3 => .wav_adpcm,
        4 => .pcm_s16,
        5 => .pcm_f32,
        6 => .aiff,
        else => return .unsupported,
    };
    const bytes = ah.result.encode(cAlloc(), fmt) catch |err| {
        setLastError(@errorName(err));
        return .synthesis_failed;
    };
    ob.* = bytes.ptr;
    ol.* = bytes.len;
    return .ok;
}

export fn ztts_bytes_free_v1(bytes: ?[*]u8, len: usize) void {
    const p = bytes orelse return;
    if (len == 0) return;
    cAlloc().free(p[0..len]);
}

pub const StreamCallbackFn = *const fn (
    samples: [*]const f32,
    sample_count: usize,
    sample_rate: u32,
    clause_index: usize,
    total_clauses: usize,
    user_data: ?*anyopaque,
) callconv(.c) bool;

export fn ztts_synthesize_stream_v1(
    engine: ?*EngineHandle,
    voice: ?*const VoiceHandle,
    text: ?[*]const u8,
    text_len: usize,
    opts: ?*const SynthOptions,
    callback: ?StreamCallbackFn,
    user_data: ?*anyopaque,
) Status {
    const eh = engine orelse return .invalid_argument;
    const vh = voice orelse return .invalid_argument;
    const tp = text orelse return .invalid_argument;
    const cb_fn = callback orelse return .invalid_argument;
    if (text_len == 0) return .invalid_argument;

    const so = parseSynthOptions(opts) orelse return .invalid_argument;

    const Bridge = struct {
        cb: StreamCallbackFn,
        ud: ?*anyopaque,
        fn invoke(raw: *anyopaque, chunk: tts.engine.StreamChunk) bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            return self.cb(chunk.samples.ptr, chunk.samples.len, chunk.sample_rate, chunk.clause_index, chunk.total_clauses, self.ud);
        }
    };
    var bridge = Bridge{ .cb = cb_fn, .ud = user_data };
    _ = eh.engine.synthesizeStream(&vh.voice, tp[0..text_len], so, @ptrCast(&bridge), Bridge.invoke) catch |err| {
        setLastError(@errorName(err));
        return switch (err) {
            error.InvalidArgument => .invalid_argument,
            error.TextTooLarge => .text_too_large,
            error.OutOfMemory => .out_of_memory,
            else => .synthesis_failed,
        };
    };
    return .ok;
}

export fn ztts_audio_destroy_v1(audio: ?*AudioHandle) void {
    const ah = audio orelse return;
    ah.result.deinit(cAlloc());
    cAlloc().free(ah.ipa_z);
    cAlloc().destroy(ah);
}

test "C ABI lifecycle: create engine, load Settlers III Jupiter, blend, pack, synthesize, encode" {
    var eng: ?*EngineHandle = null;
    try std.testing.expectEqual(Status.ok, ztts_engine_create_v1(null, &eng));
    defer ztts_engine_destroy_v1(eng);

    var jupiter: ?*VoiceHandle = null;
    try std.testing.expectEqual(Status.ok, ztts_voice_load_preset_v1(eng, "settlers.jupiter", &jupiter));
    defer ztts_voice_destroy_v1(jupiter);

    var packed_ptr: ?[*]u8 = null;
    var packed_len: usize = 0;
    try std.testing.expectEqual(Status.ok, ztts_voice_pack_v1(jupiter, &packed_ptr, &packed_len));
    defer ztts_bytes_free_v1(packed_ptr, packed_len);
    try std.testing.expect(packed_len > 64);

    const line = "Salve, Governor!";
    var aud: ?*AudioHandle = null;
    try std.testing.expectEqual(Status.ok, ztts_synthesize_v1(eng, jupiter, line.ptr, line.len, null, &aud));
    defer ztts_audio_destroy_v1(aud);

    var n_samp: usize = 0;
    _ = ztts_audio_samples_v1(aud, &n_samp);
    try std.testing.expect(n_samp > 4000);

    var wav_ptr: ?[*]u8 = null;
    var wav_len: usize = 0;
    try std.testing.expectEqual(Status.ok, ztts_audio_encode_v1(aud, 0, &wav_ptr, &wav_len));
    defer ztts_bytes_free_v1(wav_ptr, wav_len);
    try std.testing.expect(wav_len > 44);
    try std.testing.expect(ztts_audio_true_peak_db_v1(aud) <= -0.95);
    try std.testing.expect(ztts_audio_rtf_v1(aud) >= 0.0);
    try std.testing.expectEqual(@as(u32, 3), ztts_audio_engine_v1(aud));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), ztts_voice_similarity_v1(jupiter, jupiter), 1e-5);

    var json_ptr: ?[*]u8 = null;
    var json_len: usize = 0;
    try std.testing.expectEqual(Status.ok, ztts_voice_to_json_v1(jupiter, &json_ptr, &json_len));
    defer ztts_bytes_free_v1(json_ptr, json_len);
    try std.testing.expect(json_len > 32);
}
