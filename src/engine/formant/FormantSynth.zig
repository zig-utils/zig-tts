//! Zero-Download Klatt-Inspired Cascade/Parallel 5-Formant Synthesizer (24 kHz float32 mono).
//! Requires 0 bytes of external model weights; compiles straight into `zig-tts` for offline
//! synthesis, deterministic unit tests, stylized/retro character voices, and automatic fallback.
const std = @import("std");
const math = std.math;
const glottal = @import("glottal.zig");
const phonemes = @import("phonemes.zig");
const frontend = @import("../../g2p/frontend.zig");

pub const sample_rate: u32 = 24000;

pub const FormantVoiceParams = struct {
    base_f0_hz: f32 = 122.0,
    formant_shift: f32 = 1.0, // Vocal tract scale: <1.0 larger/deeper, >1.0 brighter/smaller
    open_quotient: f32 = 0.56,
    breathiness: f32 = 0.08,
    jitter: f32 = 0.006,
    shimmer: f32 = 0.025,
    expressiveness: f32 = 1.0,
    speaking_rate: f32 = 1.0,
    pitch_semitones: f32 = 0.0,
    pause_scale: f32 = 1.0,
    seed: u64 = 1,
};

/// Second-order Klatt digital resonator (`y[n] = a*x[n] + b*y[n-1] + c*y[n-2]`).
const Resonator = struct {
    a: f32 = 1.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    y1: f32 = 0.0,
    y2: f32 = 0.0,

    fn set(self: *Resonator, freq_hz: f32, bw_hz: f32, sr: f32) void {
        const f = math.clamp(freq_hz, 80.0, sr * 0.45);
        const bw = math.clamp(bw_hz, 30.0, sr * 0.35);
        const r = @exp(-math.pi * bw / sr);
        self.c = -(r * r);
        self.b = 2.0 * r * @cos(2.0 * math.pi * f / sr);
        self.a = 1.0 - self.b - self.c;
    }

    inline fn process(self: *Resonator, x: f32) f32 {
        const y = self.a * x + self.b * self.y1 + self.c * self.y2;
        self.y2 = self.y1;
        self.y1 = y;
        return y;
    }
};

/// Second-order Klatt digital anti-resonator (spectral notch zero for nasal consonants & French nasal vowels).
const AntiResonator = struct {
    a: f32 = 1.0,
    b: f32 = 0.0,
    c: f32 = 0.0,
    x1: f32 = 0.0,
    x2: f32 = 0.0,

    fn set(self: *AntiResonator, freq_hz: f32, bw_hz: f32, sr: f32) void {
        const f = math.clamp(freq_hz, 200.0, sr * 0.42);
        const bw = math.clamp(bw_hz, 60.0, sr * 0.30);
        const r = @exp(-math.pi * bw / sr);
        const c_pole = -(r * r);
        const b_pole = 2.0 * r * @cos(2.0 * math.pi * f / sr);
        const a_pole = @max(1.0 - b_pole - c_pole, 1e-4);
        self.a = 1.0 / a_pole;
        self.b = -b_pole / a_pole;
        self.c = -c_pole / a_pole;
        // Normalize DC gain to 1.0 so bypassing vs engaging has smooth loudness
        const dc = @max(@abs(self.a + self.b + self.c), 1e-4);
        self.a /= dc;
        self.b /= dc;
        self.c /= dc;
    }

    inline fn process(self: *AntiResonator, x: f32) f32 {
        const y = self.a * x + self.b * self.x1 + self.c * self.x2;
        self.x2 = self.x1;
        self.x1 = x;
        return y;
    }
};

const TimedPhone = struct {
    target: phonemes.PhonemeTarget,
    end_target: ?phonemes.PhonemeTarget = null, // Non-null for diphthongs (glides target -> end_target)
    stress_level: u8 = 0, // 0 = unstressed, 1 = secondary (ˌ), 2 = primary (ˈ)
    nasalized: bool = false,
    dur_samples: usize,
};

fn isDiphthongPair(a: u21, b: u21) bool {
    return (a == 'a' and (b == 'ɪ' or b == 'ʊ' or b == 'i')) or
        (a == 'e' and (b == 'ɪ' or b == 'i')) or
        (a == 'o' and (b == 'ʊ' or b == 'ɪ' or b == 'u')) or
        (a == 'ɔ' and (b == 'ɪ' or b == 'ʏ')) or
        ((a == 'ɪ' or a == 'ɛ' or a == 'ʊ') and b == 'ə');
}

/// Synthesize a list of phonemized segments into 24 kHz float32 mono PCM.
pub fn synthesizeSegments(
    allocator: std.mem.Allocator,
    segments: []const frontend.PhonemeSegment,
    params: FormantVoiceParams,
) ![]f32 {
    const sr_f: f32 = @floatFromInt(sample_rate);
    var out: std.ArrayList(f32) = .empty;
    errdefer out.deinit(allocator);

    var src = glottal.GlottalSource.init(sample_rate, params.seed);
    var cascade: [5]Resonator = @splat(.{});
    var nasal_zero = AntiResonator{};
    nasal_zero.set(1050.0, 260.0, sr_f);
    var fric_res = Resonator{};
    var fric_hi = Resonator{};
    var breath_res = Resonator{};
    breath_res.set(1350.0, 620.0, sr_f);
    var prev_rad: f32 = 0.0; // lip radiation differentiator (+6 dB/oct)
    var vibrato_phase: f32 = 0.0;

    const pause_scale = math.clamp(params.pause_scale, 0.25, 3.0);

    for (segments, 0..) |seg, seg_idx| {
        if (seg.ipa.len == 0) {
            if (seg.pause_after_ms > 0) {
                const n = @as(usize, @intFromFloat(@as(f32, @floatFromInt(seg.pause_after_ms)) * pause_scale * sr_f / 1000.0));
                try out.appendNTimes(allocator, 0.0, n);
            }
            continue;
        }

        const speed = math.clamp(params.speaking_rate * seg.rate_scale, 0.4, 2.5);
        const vol_scale = math.clamp(seg.volume_scale, 0.0, 2.0);
        const pitch_mult = math.pow(f32, 2.0, (params.pitch_semitones + seg.pitch_semitones) / 12.0);
        const f0_base = math.clamp(params.base_f0_hz * pitch_mult, 55.0, 440.0);

        // Decode UTF-8 codepoints once so we can detect diphthongs & combining diacritics cleanly
        var cps: std.ArrayList(u21) = .empty;
        defer cps.deinit(allocator);
        {
            var i: usize = 0;
            while (i < seg.ipa.len) {
                const sl = std.unicode.utf8ByteSequenceLength(seg.ipa[i]) catch {
                    i += 1;
                    continue;
                };
                if (i + sl > seg.ipa.len) break;
                const cp = std.unicode.utf8Decode(seg.ipa[i .. i + sl]) catch {
                    i += 1;
                    continue;
                };
                i += sl;
                try cps.append(allocator, cp);
            }
        }

        // Parse codepoints into timed phonetic targets with diphthong gliding & nasalization
        var phones: std.ArrayList(TimedPhone) = .empty;
        defer phones.deinit(allocator);

        var next_stress: u8 = 0;
        var ci: usize = 0;
        while (ci < cps.items.len) : (ci += 1) {
            const cp = cps.items[ci];
            if (cp == 'ˈ') {
                next_stress = 2;
                continue;
            }
            if (cp == 'ˌ') {
                next_stress = @max(next_stress, 1);
                continue;
            }
            if (cp == '.' or cp == 0x032F) continue; // syllable dot / non-syllabic
            if (cp == 0x0303 and phones.items.len > 0) {
                // Combining tilde -> French nasal vowel (ɑ̃, ɛ̃, ɔ̃, œ̃)
                phones.items[phones.items.len - 1].nasalized = true;
                continue;
            }
            if (cp == 'ː' and phones.items.len > 0) {
                phones.items[phones.items.len - 1].dur_samples = @intFromFloat(@as(f32, @floatFromInt(phones.items[phones.items.len - 1].dur_samples)) * 1.38);
                continue;
            }
            // Coalesce IPA affricates (`tʃ` -> `ʧ`, `dʒ` -> `ʤ`, `ts` -> `ʦ`, `dz` -> `ʣ`) for crisp single-release articulation
            if (ci + 1 < cps.items.len) {
                const nxt = cps.items[ci + 1];
                const aff_opt: ?u21 = if (cp == 't' and nxt == 'ʃ')
                    'ʧ'
                else if (cp == 'd' and nxt == 'ʒ')
                    'ʤ'
                else if (cp == 't' and nxt == 's')
                    'ʦ'
                else if (cp == 'd' and nxt == 'z')
                    'ʣ'
                else
                    null;
                if (aff_opt) |aff_cp| {
                    if (phonemes.targetForCodepoint(aff_cp)) |tgt| {
                        const dur_samp: usize = @max(64, @as(usize, @intFromFloat(tgt.dur_ms / speed * sr_f / 1000.0)));
                        try phones.append(allocator, .{ .target = tgt, .stress_level = next_stress, .dur_samples = dur_samp });
                        ci += 1;
                        continue;
                    }
                }
            }
            if (phonemes.targetForCodepoint(cp)) |tgt| {
                // Coalesce diphthongs into one gliding phone
                if (tgt.is_vowel and ci + 1 < cps.items.len and isDiphthongPair(cp, cps.items[ci + 1])) {
                    if (phonemes.targetForCodepoint(cps.items[ci + 1])) |end_tgt| {
                        const stress_dur: f32 = switch (next_stress) {
                            2 => 1.24 * seg.emphasis,
                            1 => 1.09 * @max(seg.emphasis * 0.95, 0.9),
                            else => 1.0,
                        };
                        const dur_ms = (tgt.dur_ms + end_tgt.dur_ms * 0.72) * stress_dur / speed;
                        const dur_samp: usize = @max(96, @as(usize, @intFromFloat(dur_ms * sr_f / 1000.0)));
                        try phones.append(allocator, .{
                            .target = tgt,
                            .end_target = end_tgt,
                            .stress_level = next_stress,
                            .nasalized = tgt.is_nasal,
                            .dur_samples = dur_samp,
                        });
                        next_stress = 0;
                        ci += 1;
                        continue;
                    }
                }
                const stress_dur: f32 = if (!tgt.is_vowel)
                    1.0
                else switch (next_stress) {
                    2 => 1.22 * seg.emphasis,
                    1 => 1.08,
                    else => 1.0,
                };
                const is_punct_silence = (tgt.av == 0.0 and tgt.af == 0.0 and tgt.ah == 0.0);
                const dur_ms = if (is_punct_silence) tgt.dur_ms * pause_scale / speed else tgt.dur_ms * stress_dur / speed;
                const dur_samp: usize = @max(64, @as(usize, @intFromFloat(dur_ms * sr_f / 1000.0)));
                try phones.append(allocator, .{
                    .target = tgt,
                    .stress_level = next_stress,
                    .nasalized = tgt.is_nasal,
                    .dur_samples = dur_samp,
                });
                if (tgt.is_vowel) next_stress = 0;
            }
        }

        if (phones.items.len == 0) continue;

        // Subtle natural breath inhalation before subsequent longer clauses (38 ms soft-windowed)
        if (seg_idx > 0 and phones.items.len >= 4 and params.breathiness >= 0.03) {
            const breath_n: usize = @intFromFloat(0.038 * sr_f);
            const breath_amp = math.clamp(params.breathiness * 0.14, 0.004, 0.045);
            try out.ensureUnusedCapacity(allocator, breath_n);
            for (0..breath_n) |bi| {
                const u = @as(f32, @floatFromInt(bi)) / @as(f32, @floatFromInt(breath_n));
                const env = @sin(math.pi * u);
                const bn = breath_res.process(src.nextNoise()) * breath_amp * env * env;
                try out.append(allocator, math.clamp(bn, -0.25, 0.25));
            }
        }

        // Clause-final lengthening: elongate the final vowel by 1.30x for natural cadence
        var last_vowel_idx: ?usize = null;
        for (phones.items, 0..) |p, pi| {
            if (p.target.is_vowel) last_vowel_idx = pi;
        }
        if (last_vowel_idx) |lvi| {
            phones.items[lvi].dur_samples = @intFromFloat(@as(f32, @floatFromInt(phones.items[lvi].dur_samples)) * 1.30);
        }

        var total_samples: usize = 0;
        for (phones.items) |p| total_samples += p.dur_samples;
        const start_len = out.items.len;
        try out.ensureUnusedCapacity(allocator, total_samples + 4800);

        var global_pos: usize = 0;
        const total_f: f32 = @floatFromInt(@max(total_samples, 1));
        var prev_tgt = phonemes.silence_target;

        for (phones.items, 0..) |p, pi| {
            const next_tgt = if (pi + 1 < phones.items.len) phones.items[pi + 1].target else phonemes.silence_target;
            const trans_len: usize = @min(p.dur_samples / 3, @as(usize, @intFromFloat(0.018 * sr_f)));
            const dur_f: f32 = @floatFromInt(p.dur_samples);
            const eff_end_tgt = p.end_target orelse p.target;

            for (0..p.dur_samples) |s| {
                const u_phone = @as(f32, @floatFromInt(s)) / dur_f;
                const u_clause = @as(f32, @floatFromInt(global_pos)) / total_f;
                global_pos += 1;

                // Internal diphthong glide (onset -> offglide over u in [0.22..0.85])
                var cur_f: [5]f32 = p.target.f;
                var cur_b: [5]f32 = p.target.b;
                if (p.end_target) |et| {
                    const g = math.clamp((u_phone - 0.22) / 0.63, 0.0, 1.0);
                    const sm = 0.5 * (1.0 - @cos(math.pi * g));
                    for (0..5) |k| {
                        cur_f[k] = p.target.f[k] * (1.0 - sm) + et.f[k] * sm;
                        cur_b[k] = p.target.b[k] * (1.0 - sm) + et.b[k] * sm;
                    }
                }

                // Smooth coarticulation interpolation at phone edges
                if (s < trans_len and trans_len > 0) {
                    const a = 0.5 * (1.0 - @cos(math.pi * @as(f32, @floatFromInt(s)) / @as(f32, @floatFromInt(trans_len))));
                    for (0..5) |k| {
                        cur_f[k] = prev_tgt.f[k] * (1.0 - a) + cur_f[k] * a;
                        cur_b[k] = prev_tgt.b[k] * (1.0 - a) + cur_b[k] * a;
                    }
                } else if (s + trans_len > p.dur_samples and trans_len > 0) {
                    const rem = p.dur_samples - s;
                    const a = 0.5 * (1.0 - @cos(math.pi * @as(f32, @floatFromInt(rem)) / @as(f32, @floatFromInt(trans_len))));
                    for (0..5) |k| {
                        cur_f[k] = next_tgt.f[k] * (1.0 - a) + cur_f[k] * a;
                        cur_b[k] = next_tgt.b[k] * (1.0 - a) + cur_b[k] * a;
                    }
                }

                // Prosody F0 contour: gentle onset scoop + declination + stress accent + 5.2 Hz micro-vibrato + terminal intonation
                var f0_mod: f32 = 1.0 - 0.14 * u_clause;
                if (u_clause < 0.06) {
                    const r = u_clause / 0.06;
                    f0_mod *= 0.94 + 0.06 * (0.5 * (1.0 - @cos(math.pi * r)));
                }
                if (p.stress_level > 0 and p.target.is_vowel) {
                    const f0_boost: f32 = if (p.stress_level == 2) 0.14 * seg.emphasis else 0.06;
                    f0_mod += f0_boost * params.expressiveness * @sin(math.pi * u_phone);
                    if (p.stress_level == 2) {
                        vibrato_phase += 2.0 * math.pi * 5.2 / sr_f;
                        f0_mod += 0.006 * params.expressiveness * @sin(vibrato_phase) * @sin(math.pi * u_phone);
                    }
                }
                switch (seg.intonation) {
                    .interrogative => {
                        if (u_clause > 0.70) {
                            const t = (u_clause - 0.70) / 0.30;
                            const s_curve = 0.5 * (1.0 - @cos(math.pi * t));
                            f0_mod += 0.28 * params.expressiveness * s_curve;
                        }
                    },
                    .exclamative => {
                        const arc = @sin(math.pi * math.pow(f32, math.clamp(u_clause, 0.0, 1.0), 0.72));
                        f0_mod += 0.16 * params.expressiveness * arc;
                    },
                    .declarative => {
                        if (u_clause > 0.84) f0_mod -= 0.11 * ((u_clause - 0.84) / 0.16);
                    },
                    .continuation => {
                        if (u_clause > 0.78) f0_mod += 0.07 * params.expressiveness * ((u_clause - 0.78) / 0.22);
                    },
                }
                const f0_now = math.clamp(f0_base * f0_mod, 48.0, 520.0);

                // Update resonators every 16 samples (0.67 ms control frame)
                if ((s & 15) == 0) {
                    const bw_shift = math.clamp(params.formant_shift, 0.85, 1.25);
                    for (0..5) |k| {
                        const bw_scale: f32 = (if (p.nasalized and k == 0) @as(f32, 1.45) else @as(f32, 1.0)) * bw_shift;
                        cascade[k].set(cur_f[k] * params.formant_shift, cur_b[k] * bw_scale, sr_f);
                    }
                    if (p.nasalized) {
                        nasal_zero.set(1050.0 * math.clamp(params.formant_shift, 0.82, 1.25), 250.0, sr_f);
                    }
                    fric_res.set(p.target.fric_hz * bw_shift, p.target.fric_bw, sr_f);
                    if (p.target.fric_hz >= 4000.0) {
                        fric_hi.set(@min(p.target.fric_hz * 1.42 * bw_shift, sr_f * 0.44), p.target.fric_bw * 1.35, sr_f);
                    }
                }

                // Stop closure -> release burst + voiceless VOT aspiration envelope
                var av = p.target.av;
                var af = p.target.af;
                var ah = p.target.ah;
                if (p.target.is_stop) {
                    if (u_phone < 0.54) {
                        av *= 0.16;
                        af = 0.0;
                        ah = 0.0;
                    } else if (u_phone < 0.72) {
                        const burst = @sin(math.pi * (u_phone - 0.54) / 0.18);
                        af *= burst * 1.45;
                        ah *= burst * 1.15;
                    } else {
                        // Voiceless VOT aspiration tail into following vowel
                        const vot = 1.0 - (u_phone - 0.72) / 0.28;
                        af *= 0.18 * vot;
                        ah *= if (p.target.av == 0.0 and next_tgt.is_vowel) 0.95 * vot else 0.20 * vot;
                    }
                }

                // Subtle phrase-final glottal fry / vocal creak on declarative endings for low voices
                const creak: f32 = if (seg.intonation == .declarative and u_clause > 0.88 and f0_now < 145.0)
                    (u_clause - 0.88) / 0.12
                else
                    0.0;

                // Voiced cascade branch with rhythmic stress prominence & anticipatory nasal coarticulation
                const stress_gain: f32 = if (p.target.is_vowel and p.stress_level == 2)
                    1.0 + 0.18 * math.clamp(seg.emphasis, 0.5, 1.8) * @sin(math.pi * u_phone)
                else if (p.target.is_vowel and p.stress_level == 1)
                    1.0 + 0.08 * @sin(math.pi * u_phone)
                else
                    1.0;
                const g_in = src.nextSample(.{
                    .f0_hz = f0_now * (1.0 - 0.06 * creak),
                    .open_quotient = params.open_quotient,
                    .breathiness = params.breathiness,
                    .jitter = math.clamp(params.jitter + 0.025 * creak, 0.002, 0.06),
                    .shimmer = math.clamp(params.shimmer + 0.05 * creak, 0.01, 0.14),
                });
                const asp_in = src.nextNoise() * ah * 0.26;
                var voiced = g_in * av * stress_gain + asp_in;
                for (0..5) |k| voiced = cascade[k].process(voiced);
                // Keep anti-resonator delay line continuously updated to prevent clicks on nasal onset
                const notched = nasal_zero.process(voiced);
                const nasal_mix: f32 = if (p.nasalized)
                    0.65
                else if (p.target.is_vowel and next_tgt.is_nasal and u_phone > 0.65)
                    0.30 * ((u_phone - 0.65) / 0.35)
                else
                    0.0;
                if (nasal_mix > 0.0) {
                    voiced = voiced * (1.0 - nasal_mix) + notched * nasal_mix;
                }

                // Parallel frication branch (dual-band shaping on sibilants >= 4 kHz)
                const f_noise = src.nextNoise();
                var fric = fric_res.process(f_noise) * af * 0.28;
                if (p.target.fric_hz >= 4000.0 and af > 0.01) {
                    fric = fric * 0.78 + fric_hi.process(f_noise) * af * 0.11;
                }

                // Lip radiation filter (first-order pre-emphasis) + SSML volume scaling
                const raw = voiced * 0.35 + fric;
                const rad = (raw - 0.82 * prev_rad) * vol_scale;
                prev_rad = raw;

                try out.append(allocator, math.clamp(rad, -0.98, 0.98));
            }
            prev_tgt = eff_end_tgt;
        }

        // Smooth 5ms raised-cosine (Hann) fade-in/out on clause edges to guarantee zero clicks
        const clause_len = out.items.len - start_len;
        const fade = @min(clause_len / 2, 120);
        for (0..fade) |k| {
            const u = @as(f32, @floatFromInt(k)) / @as(f32, @floatFromInt(@max(fade, 1)));
            const w = 0.5 * (1.0 - @cos(math.pi * u));
            out.items[start_len + k] *= w;
            out.items[out.items.len - 1 - k] *= w;
        }

        if (seg.pause_after_ms > 0) {
            const n = @as(usize, @intFromFloat(@as(f32, @floatFromInt(seg.pause_after_ms)) * pause_scale * sr_f / 1000.0));
            try out.appendNTimes(allocator, 0.0, n);
            // Reset filter memories across silence boundaries to avoid residual ringing bleed
            for (&cascade) |*r| {
                r.y1 = 0.0;
                r.y2 = 0.0;
            }
            nasal_zero.x1 = 0.0;
            nasal_zero.x2 = 0.0;
            prev_rad = 0.0;
        }
    }

    return out.toOwnedSlice(allocator);
}

test "FormantSynth produces bounded non-silent audio with zero downloads" {
    const a = std.testing.allocator;
    var g2p = try frontend.phonemize(a, "Salve, Governor! Raise the Roman colony.", .{ .locale = .en });
    defer g2p.deinit(a);

    const pcm = try synthesizeSegments(a, g2p.segments, .{ .base_f0_hz = 110.0, .formant_shift = 0.95 });
    defer a.free(pcm);

    try std.testing.expect(pcm.len > 12000); // > 0.5 seconds
    var peak: f32 = 0.0;
    for (pcm) |s| {
        try std.testing.expect(math.isFinite(s));
        peak = @max(peak, @abs(s));
    }
    try std.testing.expect(peak > 0.02 and peak <= 1.0);

    // Verify German diphthong `ɔʏ` and French `ɥ` targets synthesize cleanly
    try std.testing.expect(phonemes.targetForCodepoint('ʏ') != null);
    try std.testing.expect(phonemes.targetForCodepoint('ɥ') != null);
    try std.testing.expect(phonemes.targetForCodepoint('ʦ') != null);
    try std.testing.expect(phonemes.targetForCodepoint('ʔ') != null);
}
