//! Unified `TtsEngine` coordinating:
//! - Pure-Zig G2P (`en`/`de`/`fr`, custom lexicons, SSML-lite/IPA markup)
//! - Voice loading, preset lookup, SLERP blending, and cloning
//! - Hybrid Backend Selection (Kokoro-82M / VITS / Zero-Download Formant fallback)
//! - `zig-audio` Character Mastering FX Rack + LUFS normalization
//! - Multi-format encoding (WAV, FLAC, IMA-ADPCM, PCM) & streaming chunk callback
const std = @import("std");
const math = std.math;
const frontend = @import("../g2p/frontend.zig");
const vocab = @import("../g2p/vocab.zig");
const lexicon_mod = @import("../g2p/lexicon.zig");
const voice_mod = @import("../voice/Voice.zig");
const presets = @import("../voice/presets.zig");
const pack = @import("../voice/pack.zig");
const blend = @import("../voice/blend.zig");
const clone_mod = @import("../voice/clone.zig");
const formant = @import("formant/FormantSynth.zig");
const kokoro = @import("kokoro/KokoroModel.zig");
const vits = @import("vits/VitsModel.zig");
const fx_chain = @import("../fx/Chain.zig");
const master = @import("../fx/master.zig");

pub const Voice = voice_mod.Voice;
pub const Locale = vocab.Locale;
pub const OutputFormat = master.OutputFormat;

pub const EngineOptions = struct {
    threads: usize = 2,
    allow_fallback: bool = true,
    kokoro_model_bytes: ?[]const u8 = null,
    vits_model_bytes: ?[]const u8 = null,
};

pub const SynthOptions = struct {
    engine: voice_mod.EnginePreference = .auto,
    locale: ?Locale = null,
    style: ?[]const u8 = null,
    speed: f32 = 0.0, // 0.0 = voice default
    pitch_semitones: f32 = 0.0, // additive offset over voice default
    sample_rate: u32 = 0, // 0 = native 24000 Hz
    seed: u64 = 1,
    apply_fx: bool = true,
    strict_markup: bool = false,
};

pub const StreamChunk = struct {
    clause_index: usize,
    total_clauses: usize,
    samples: []const f32,
    sample_rate: u32,
    ipa: []const u8,
};

pub const StreamCallback = *const fn (ctx: *anyopaque, chunk: StreamChunk) bool;

pub const AudioResult = struct {
    samples: []f32,
    sample_rate: u32,
    channels: u8 = 1,
    ipa: []u8,
    engine_used: voice_mod.EnginePreference,
    lufs: f32,
    true_peak_db: f32,
    rtf: f64,

    pub fn deinit(self: *AudioResult, allocator: std.mem.Allocator) void {
        allocator.free(self.samples);
        allocator.free(self.ipa);
        self.* = undefined;
    }

    pub fn encode(self: *const AudioResult, allocator: std.mem.Allocator, format: OutputFormat) ![]u8 {
        return master.encode(allocator, self.samples, self.sample_rate, format);
    }
};

pub const TtsEngine = struct {
    allocator: std.mem.Allocator,
    threads: usize,
    allow_fallback: bool,
    kokoro_model: ?kokoro.KokoroModel = null,
    vits_model: ?vits.VitsModel = null,
    global_lexicon: lexicon_mod.Lexicon,

    pub fn init(allocator: std.mem.Allocator, opts: EngineOptions) !TtsEngine {
        var eng = TtsEngine{
            .allocator = allocator,
            .threads = @max(1, @min(opts.threads, 4)),
            .allow_fallback = opts.allow_fallback,
            .global_lexicon = lexicon_mod.Lexicon.init(allocator),
        };
        errdefer eng.deinit();

        // Preload Settlers III lore lexicon globally as secondary baseline
        try eng.global_lexicon.loadJson(presets.settlers_lexicon_json, .en);

        if (opts.kokoro_model_bytes) |kb| {
            eng.kokoro_model = try kokoro.KokoroModel.loadFromBytes(allocator, kb);
        }
        if (opts.vits_model_bytes) |vb| {
            eng.vits_model = try vits.VitsModel.loadFromBytes(allocator, vb);
        }
        return eng;
    }

    pub fn deinit(self: *TtsEngine) void {
        if (self.kokoro_model) |*km| km.deinit();
        if (self.vits_model) |*vm| vm.deinit();
        self.global_lexicon.deinit();
        self.* = undefined;
    }

    pub fn hasKokoro(self: *const TtsEngine) bool {
        return self.kokoro_model != null;
    }

    pub fn hasVits(self: *const TtsEngine) bool {
        return self.vits_model != null;
    }

    /// Hot-load or replace the Kokoro-82M neural checkpoint on a live engine.
    pub fn loadKokoroBytes(self: *TtsEngine, bytes: []const u8) !void {
        const km = try kokoro.KokoroModel.loadFromBytes(self.allocator, bytes);
        if (self.kokoro_model) |*old| old.deinit();
        self.kokoro_model = km;
    }

    /// Hot-load or replace the VITS/Piper neural checkpoint on a live engine.
    pub fn loadVitsBytes(self: *TtsEngine, bytes: []const u8) !void {
        const vm = try vits.VitsModel.loadFromBytes(self.allocator, bytes);
        if (self.vits_model) |*old| old.deinit();
        self.vits_model = vm;
    }

    /// Add or override a custom pronunciation entry (`word -> IPA`) in the engine's global lexicon.
    pub fn addLexiconEntry(self: *TtsEngine, locale: Locale, word: []const u8, ipa: []const u8) !void {
        try self.global_lexicon.put(locale, word, ipa);
    }

    /// Merge a JSON lexicon (`{"word":"ipa"}` or `{"en":{...},"de":{...}}`) into the engine's global lexicon.
    pub fn loadLexiconJson(self: *TtsEngine, json_bytes: []const u8, default_locale: Locale) !void {
        try self.global_lexicon.loadJson(json_bytes, default_locale);
    }

    /// Resolve a voice by built-in preset ID (e.g. `"settlers.jupiter"`, `"narrator"`).
    pub fn loadPresetVoice(self: *const TtsEngine, id: []const u8) !Voice {
        return (try presets.loadBuiltin(self.allocator, id)) orelse error.VoiceNotFound;
    }

    /// Load a voice from `.voice.json` or `.zvoice` binary bytes.
    pub fn loadVoiceBytes(self: *const TtsEngine, bytes: []const u8) !Voice {
        return pack.loadFromBytes(self.allocator, bytes);
    }

    /// Create a brand-new custom voice by SLERP-blending existing preset/custom voices + traits.
    pub fn blendVoices(
        self: *const TtsEngine,
        name: []const u8,
        entries: []const voice_mod.BlendComponent,
        traits: voice_mod.Traits,
        prosody: voice_mod.Prosody,
        fx: voice_mod.FxSpec,
    ) !Voice {
        if (entries.len == 0 or entries.len > 16) return error.InvalidArgument;
        var bases_buf: [16][voice_mod.style_dim]f32 = undefined;
        var comps_buf: [16]blend.WeightedVector = undefined;
        var weighted_f0: f32 = 0.0;
        var w_sum: f32 = 0.0;
        var primary_locale: Locale = .en;
        var max_w: f32 = -1.0;

        const blends_copy = try self.allocator.alloc(voice_mod.BlendComponent, entries.len);
        var blends_inited: usize = 0;
        errdefer {
            for (blends_copy[0..blends_inited]) |bc| self.allocator.free(@constCast(bc.voice_id));
            self.allocator.free(blends_copy);
        }

        for (entries, 0..) |e, i| {
            const safe_w: f32 = if (math.isFinite(e.weight)) @max(e.weight, 0.0) else 0.0;
            const safe_pw: f32 = if (math.isFinite(e.prosody_weight) and e.prosody_weight >= 0.0) e.prosody_weight else safe_w;
            blends_copy[i] = .{
                .voice_id = try self.allocator.dupe(u8, e.voice_id),
                .weight = safe_w,
                .prosody_weight = if (math.isFinite(e.prosody_weight)) e.prosody_weight else -1.0,
            };
            blends_inited = i + 1;
            if (try presets.loadBuiltin(self.allocator, e.voice_id)) |preset_v| {
                var pv = preset_v;
                defer pv.deinit(self.allocator);
                if (pv.styleForLength(0)) |sv| {
                    @memcpy(&bases_buf[i], sv);
                } else {
                    bases_buf[i] = blend.deterministicBaseStyle(e.voice_id);
                }
                weighted_f0 += pv.formant.base_f0_hz * safe_w;
                if (safe_w > max_w) {
                    max_w = safe_w;
                    primary_locale = pv.locale;
                }
            } else {
                bases_buf[i] = blend.deterministicBaseStyle(e.voice_id);
                weighted_f0 += 124.0 * safe_w;
            }
            w_sum += safe_w;
            comps_buf[i] = .{
                .vec = &bases_buf[i],
                .timbre_weight = safe_w,
                .prosody_weight = safe_pw,
            };
        }

        var style_vec: [voice_mod.style_dim]f32 = undefined;
        blend.blendStyleVectors(comps_buf[0..entries.len], .slerp, &style_vec);
        blend.applyTraitSculpting(&style_vec, traits);

        const base_f0 = if (w_sum > 1e-6) weighted_f0 / w_sum else 124.0;
        const id_str = try std.fmt.allocPrint(self.allocator, "custom.{s}", .{name});
        errdefer self.allocator.free(id_str);
        const name_str = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(name_str);
        const desc_str = try self.allocator.dupe(u8, "Custom blended voice");
        errdefer self.allocator.free(desc_str);
        const style_copy = try self.allocator.dupe(f32, &style_vec);
        errdefer self.allocator.free(style_copy);

        return Voice{
            .id = id_str,
            .name = name_str,
            .description = desc_str,
            .locale = primary_locale,
            .blends = blends_copy,
            .traits = traits,
            .prosody = prosody,
            .formant = .{
                .base_f0_hz = math.clamp(base_f0 * (1.0 - traits.depth * 0.18), 65.0, 320.0),
                .open_quotient = math.clamp(0.56 + traits.breathiness * 0.20, 0.40, 0.78),
            },
            .fx = fx,
            .style_rows = 1,
            .style_vector = style_copy,
        };
    }

    pub fn cloneFromPcm(self: *const TtsEngine, pcm: []const f32, sample_rate: u32, opts: clone_mod.CloneOptions) !Voice {
        const res = try clone_mod.cloneFromPcm(self.allocator, pcm, sample_rate, opts);
        return res.voice;
    }

    /// Synthesize `text` using `voice`, selecting the best available backend (Kokoro -> VITS -> Formant)
    /// and mastering through the character's `zig-audio` FX rack.
    pub fn synthesize(
        self: *const TtsEngine,
        voice: *const Voice,
        text: []const u8,
        opts: SynthOptions,
    ) !AudioResult {
        if (text.len == 0) return error.EmptyInput;
        if (opts.sample_rate != 0 and (opts.sample_rate < 8000 or opts.sample_rate > 192000)) {
            return error.InvalidArgument;
        }
        const clock_io = std.Io.Threaded.global_single_threaded.io();
        const t_start = std.Io.Clock.awake.now(clock_io);
        const locale = opts.locale orelse voice.locale;

        // Build per-voice lexicon if attached
        var voice_lex: ?lexicon_mod.Lexicon = null;
        defer if (voice_lex) |*vl| vl.deinit();
        if (voice.lexicon_json) |lj| {
            var vl = lexicon_mod.Lexicon.init(self.allocator);
            vl.loadJson(lj, locale) catch {};
            voice_lex = vl;
        }

        // 1. Pure-Zig G2P
        var g2p = try frontend.phonemize(self.allocator, text, .{
            .locale = locale,
            .strict_markup = opts.strict_markup,
            .lexicon = if (voice_lex) |*vl| vl else null,
            .secondary_lexicon = &self.global_lexicon,
        });
        defer g2p.deinit(self.allocator);

        return self.synthesizeSegmentsInternal(voice, locale, g2p.segments, g2p.full_ipa, opts, clock_io, t_start);
    }

    fn synthesizeSegmentsInternal(
        self: *const TtsEngine,
        voice: *const Voice,
        locale: Locale,
        segments: []const frontend.PhonemeSegment,
        full_ipa: []const u8,
        opts: SynthOptions,
        clock_io: std.Io,
        t_start: std.Io.Timestamp,
    ) !AudioResult {
        // 2. Resolve effective prosody + named style override
        const eff = voice.effectiveProsody(opts.style);
        const speed = if (opts.speed > 0.0) opts.speed else eff.prosody.speaking_rate;
        const pitch_st = eff.prosody.pitch_semitones + opts.pitch_semitones;

        // 3. Select synthesis backend
        const desired = if (opts.engine != .auto) opts.engine else voice.engine;
        const chosen: voice_mod.EnginePreference = blk: {
            if (desired == .kokoro and self.kokoro_model != null) break :blk .kokoro;
            if (desired == .vits and self.vits_model != null) break :blk .vits;
            if (desired == .formant) break :blk .formant;
            if (desired == .auto) {
                if (locale == .de and self.vits_model != null) break :blk .vits;
                if (self.kokoro_model != null) break :blk .kokoro;
                if (self.vits_model != null) break :blk .vits;
            }
            if (self.allow_fallback) break :blk .formant;
            return error.ModelNotLoaded;
        };

        var raw_pcm: []f32 = undefined;
        var native_sr: u32 = formant.sample_rate;

        switch (chosen) {
            .kokoro => {
                const km = &self.kokoro_model.?;
                const ids = try vocab.encodeKokoroTokens(self.allocator, full_ipa);
                defer self.allocator.free(ids);
                const fallback_style = blend.deterministicBaseStyle(voice.id);
                const bank_style = km.lookupVoiceStyle(voice.id, ids.len) orelse (if (voice.blends.len == 1) km.lookupVoiceStyle(voice.blends[0].voice_id, ids.len) else null);
                const style_vec = bank_style orelse voice.styleForLength(ids.len) orelse &fallback_style;
                raw_pcm = try km.synthesize(self.allocator, ids, style_vec, .{
                    .speed = speed,
                    .pitch_semitones = pitch_st,
                    .expressiveness = eff.expressiveness,
                    .seed = opts.seed,
                    .n_threads = self.threads,
                });
                native_sr = kokoro.sample_rate;
            },
            .vits => {
                const vm = &self.vits_model.?;
                const ids = if (vm.piper_config) |*pc|
                    try pc.encodeIpa(self.allocator, full_ipa)
                else
                    try vocab.encodeKokoroTokens(self.allocator, full_ipa);
                defer self.allocator.free(ids);
                raw_pcm = try vm.synthesize(self.allocator, ids, .{
                    .length_scale = 1.0 / math.clamp(speed, 0.4, 2.5),
                    .speaker_id = voice.vits_speaker_id,
                    .seed = opts.seed,
                    .n_threads = self.threads,
                });
                native_sr = if (vm.piper_config) |pc| pc.sample_rate else vits.sample_rate;
            },
            .formant, .auto => {
                raw_pcm = try formant.synthesizeSegments(self.allocator, segments, .{
                    .base_f0_hz = voice.formant.base_f0_hz,
                    .formant_shift = eff.prosody.formant_shift,
                    .open_quotient = math.clamp(voice.formant.open_quotient + voice.traits.breathiness * 0.16, 0.38, 0.80),
                    .breathiness = math.clamp(0.06 + voice.traits.breathiness * 0.45, 0.02, 0.60),
                    .jitter = math.clamp(0.004 + voice.traits.rasp * 0.02 + @max(voice.traits.age, 0.0) * 0.01, 0.002, 0.035),
                    .shimmer = math.clamp(0.015 + voice.traits.rasp * 0.06, 0.01, 0.10),
                    .expressiveness = eff.expressiveness,
                    .speaking_rate = speed,
                    .pitch_semitones = pitch_st,
                    .pause_scale = eff.prosody.pause_scale,
                    .seed = opts.seed,
                });
                native_sr = formant.sample_rate;
            },
        }
        defer self.allocator.free(raw_pcm);

        // 4. Character Mastering FX Chain
        var mastered_pcm: []f32 = undefined;
        var report = fx_chain.MasterReport{ .integrated_lufs = -16.0, .true_peak_db = -1.0, .gain_applied_db = 0.0 };
        if (opts.apply_fx) {
            const mres = try fx_chain.processChain(self.allocator, raw_pcm, native_sr, voice.fx, eff.reverb_wet);
            mastered_pcm = mres.pcm;
            report = mres.report;
        } else {
            mastered_pcm = try self.allocator.dupe(f32, raw_pcm);
            const st = master.analyzePcm(mastered_pcm, native_sr);
            report = .{ .integrated_lufs = st.rms_db, .true_peak_db = st.peak_db, .gain_applied_db = 0.0 };
        }
        defer self.allocator.free(mastered_pcm);

        // 5. Optional target sample rate conversion
        const final_audio = try master.resampleMonoIfNeeded(self.allocator, mastered_pcm, native_sr, opts.sample_rate);
        errdefer self.allocator.free(final_audio.data);

        const ipa_copy = try self.allocator.dupe(u8, full_ipa);
        errdefer self.allocator.free(ipa_copy);

        const elapsed_ns = t_start.durationTo(std.Io.Clock.awake.now(clock_io)).nanoseconds;
        const elapsed_sec: f64 = if (elapsed_ns > 0) @as(f64, @floatFromInt(elapsed_ns)) / 1_000_000_000.0 else 0.0;
        const audio_dur_sec: f64 = if (final_audio.rate > 0 and final_audio.data.len > 0)
            @as(f64, @floatFromInt(final_audio.data.len)) / @as(f64, @floatFromInt(final_audio.rate))
        else
            0.0;
        const rtf: f64 = if (audio_dur_sec > 1e-6) elapsed_sec / audio_dur_sec else 0.0;

        return AudioResult{
            .samples = final_audio.data,
            .sample_rate = final_audio.rate,
            .channels = 1,
            .ipa = ipa_copy,
            .engine_used = chosen,
            .lufs = report.integrated_lufs,
            .true_peak_db = report.true_peak_db,
            .rtf = rtf,
        };
    }

    /// Low-latency clause-by-clause streaming synthesis: phonemizes once (preserving multi-sentence
    /// SSML/markup without double-normalization) and delivers mastered PCM chunks per clause.
    /// Returning `false` from `cb` cancels remaining clauses.
    pub fn synthesizeStream(
        self: *const TtsEngine,
        voice: *const Voice,
        text: []const u8,
        opts: SynthOptions,
        ctx: *anyopaque,
        cb: StreamCallback,
    ) !usize {
        if (text.len == 0) return error.EmptyInput;
        if (opts.sample_rate != 0 and (opts.sample_rate < 8000 or opts.sample_rate > 192000)) {
            return error.InvalidArgument;
        }
        const locale = opts.locale orelse voice.locale;

        var voice_lex: ?lexicon_mod.Lexicon = null;
        defer if (voice_lex) |*vl| vl.deinit();
        if (voice.lexicon_json) |lj| {
            var vl = lexicon_mod.Lexicon.init(self.allocator);
            vl.loadJson(lj, locale) catch {};
            voice_lex = vl;
        }

        var g2p = try frontend.phonemize(self.allocator, text, .{
            .locale = locale,
            .strict_markup = opts.strict_markup,
            .max_clause_chars = 280,
            .lexicon = if (voice_lex) |*vl| vl else null,
            .secondary_lexicon = &self.global_lexicon,
        });
        defer g2p.deinit(self.allocator);

        // Group segments into speech chunks (preserving any leading pause before the first chunk
        // and absorbing trailing pause segments into their preceding speech chunk)
        const ChunkRange = struct { start: usize, end: usize, primary: usize };
        var ranges: std.ArrayList(ChunkRange) = .empty;
        defer ranges.deinit(self.allocator);
        var idx: usize = 0;
        var pending_start: usize = 0;
        while (idx < g2p.segments.len) {
            if (g2p.segments[idx].ipa.len == 0) {
                idx += 1;
                continue;
            }
            const start = pending_start;
            const primary = idx;
            idx += 1;
            while (idx < g2p.segments.len and g2p.segments[idx].ipa.len == 0) : (idx += 1) {}
            try ranges.append(self.allocator, .{ .start = start, .end = idx, .primary = primary });
            pending_start = idx;
        }

        const clock_io = std.Io.Threaded.global_single_threaded.io();
        var delivered: usize = 0;
        for (ranges.items, 0..) |r, ci| {
            const t_start = std.Io.Clock.awake.now(clock_io);
            var res = try self.synthesizeSegmentsInternal(
                voice,
                locale,
                g2p.segments[r.start..r.end],
                g2p.segments[r.primary].ipa,
                opts,
                clock_io,
                t_start,
            );
            defer res.deinit(self.allocator);
            delivered += 1;
            const keep_going = cb(ctx, .{
                .clause_index = ci,
                .total_clauses = ranges.items.len,
                .samples = res.samples,
                .sample_rate = res.sample_rate,
                .ipa = res.ipa,
            });
            if (!keep_going) break;
        }
        return delivered;
    }
};

test "TtsEngine synthesizes Settlers III characters and blended custom voices offline" {
    const a = std.testing.allocator;
    var eng = try TtsEngine.init(a, .{});
    defer eng.deinit();

    var jupiter = try eng.loadPresetVoice("settlers.jupiter");
    defer jupiter.deinit(a);
    var audio_res = try eng.synthesize(&jupiter, "Fill the treasury with honest gold, Captain!", .{ .style = "commanding" });
    defer audio_res.deinit(a);
    try std.testing.expect(audio_res.samples.len > 12000);
    try std.testing.expect(audio_res.true_peak_db <= -0.95);
    try std.testing.expect(math.isFinite(audio_res.rtf) and audio_res.rtf >= 0.0);
    try std.testing.expectError(error.InvalidArgument, eng.synthesize(&jupiter, "Hello", .{ .sample_rate = 100 }));

    var custom = try eng.blendVoices("king", &.{
        .{ .voice_id = "settlers.jupiter", .weight = 0.6 },
        .{ .voice_id = "settlers.horus", .weight = 0.4 },
    }, .{ .depth = 0.5, .warmth = 0.3 }, .{ .pitch_semitones = -1.5 }, .{ .reverb_preset = .large_hall, .reverb_wet = 0.18 });
    defer custom.deinit(a);
    var c_res = try eng.synthesize(&custom, "Raise the watchtowers!", .{});
    defer c_res.deinit(a);
    try std.testing.expect(c_res.samples.len > 6000);

    // Streaming with strict multi-sentence SSML + early cancellation
    const Counter = struct {
        count: usize = 0,
        stop_after: usize = 99,
        fn cb(raw: *anyopaque, chunk: StreamChunk) bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            self.count += 1;
            if (chunk.samples.len == 0) return false;
            return self.count < self.stop_after;
        }
    };
    var ctr = Counter{};
    const n_full = try eng.synthesizeStream(&jupiter, "<speak><prosody rate=\"90%\">Salve, Governor! Raise the watchtowers! Victory is ours.</prosody></speak>", .{ .strict_markup = true }, @ptrCast(&ctr), Counter.cb);
    try std.testing.expectEqual(@as(usize, 3), n_full);

    var ctr2 = Counter{ .stop_after = 1 };
    const n_cancel = try eng.synthesizeStream(&jupiter, "First clause! Second clause! Third clause.", .{}, @ptrCast(&ctr2), Counter.cb);
    try std.testing.expectEqual(@as(usize, 1), n_cancel);
}
