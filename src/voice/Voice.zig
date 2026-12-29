//! Core `Voice` data model: identity (multi-voice blends, cloned embeddings, semantic traits),
//! prosody controls, named delivery styles/emotions, mastering FX recipe, and per-voice lexicon.
const std = @import("std");
const vocab = @import("../g2p/vocab.zig");

pub const Locale = vocab.Locale;
pub const style_dim: usize = 256; // Kokoro-82M: [0..128] timbre + [128..256] prosody

pub const EnginePreference = enum {
    auto,
    kokoro,
    vits,
    formant,

    pub fn parse(s: []const u8) EnginePreference {
        if (std.ascii.eqlIgnoreCase(s, "kokoro")) return .kokoro;
        if (std.ascii.eqlIgnoreCase(s, "vits") or std.ascii.eqlIgnoreCase(s, "piper")) return .vits;
        if (std.ascii.eqlIgnoreCase(s, "formant")) return .formant;
        return .auto;
    }
};

pub const InterpolationMode = enum {
    slerp,
    linear,
};

pub const BlendComponent = struct {
    voice_id: []const u8,
    weight: f32 = 1.0,
    /// Optional separate prosody weight (<0 means reuse `weight`).
    prosody_weight: f32 = -1.0,
};

pub const Traits = struct {
    age: f32 = 0.0, // -1.0 youthful .. +1.0 elder
    depth: f32 = 0.0, // -1.0 bright .. +1.0 deep/resonant
    warmth: f32 = 0.0, // -1.0 crisp .. +1.0 warm/velvet
    rasp: f32 = 0.0, // 0.0 clean .. 1.0 weathered/gravelly
    breathiness: f32 = 0.0, // 0.0 .. 1.0
    expressiveness: f32 = 1.0, // 0.0 stoic .. 2.0 dramatic
};

pub const Prosody = struct {
    speaking_rate: f32 = 1.0, // 0.5 .. 2.0
    pitch_semitones: f32 = 0.0, // -12.0 .. +12.0
    formant_shift: f32 = 1.0, // 0.75 .. 1.35
    pause_scale: f32 = 1.0, // 0.5 .. 2.0
};

pub const FormantFallback = struct {
    base_f0_hz: f32 = 124.0,
    open_quotient: f32 = 0.56,
};

pub const EqBandSpec = struct {
    filter_type: enum { low_shelf, high_shelf, peak, high_pass, low_pass } = .peak,
    freq_hz: f32 = 1000.0,
    gain_db: f32 = 0.0,
    q: f32 = 0.707,
};

pub const ReverbPresetKind = enum {
    none,
    small_room,
    medium_room,
    large_hall,
    cathedral,
    plate,

    pub fn parse(s: []const u8) ReverbPresetKind {
        if (std.ascii.eqlIgnoreCase(s, "small_room")) return .small_room;
        if (std.ascii.eqlIgnoreCase(s, "medium_room")) return .medium_room;
        if (std.ascii.eqlIgnoreCase(s, "large_hall")) return .large_hall;
        if (std.ascii.eqlIgnoreCase(s, "cathedral")) return .cathedral;
        if (std.ascii.eqlIgnoreCase(s, "plate")) return .plate;
        return .none;
    }
};

pub const SaturationMode = enum {
    none,
    tape,
    tube,
};

pub const FxSpec = struct {
    enabled: bool = true,
    high_pass_hz: f32 = 60.0,
    eq_bands: [6]EqBandSpec = @splat(.{}),
    eq_count: usize = 0,
    deesser_enabled: bool = true,
    deesser_freq_hz: f32 = 6500.0,
    deesser_threshold_db: f32 = -22.0,
    compressor_enabled: bool = true,
    compressor_threshold_db: f32 = -18.0,
    compressor_ratio: f32 = 3.0,
    compressor_attack_ms: f32 = 8.0,
    compressor_release_ms: f32 = 90.0,
    saturation_mode: SaturationMode = .none,
    saturation_drive: f32 = 0.0,
    divine_enabled: bool = false,
    divine_sub_db: f32 = -22.0,
    divine_chorus_wet: f32 = 0.10,
    reverb_preset: ReverbPresetKind = .none,
    reverb_wet: f32 = 0.0,
    reverb_predelay_ms: u32 = 15,
    loudness_lufs: f32 = -16.0,
    true_peak_db: f32 = -1.0,
    trim_silence: bool = true,
};

pub const StyleOverride = struct {
    name: []const u8,
    speaking_rate: ?f32 = null,
    pitch_semitones: ?f32 = null,
    expressiveness: ?f32 = null,
    reverb_wet: ?f32 = null,
};

pub const Voice = struct {
    id: []u8,
    name: []u8,
    description: []u8,
    locale: Locale = .en,
    engine: EnginePreference = .auto,
    fallback_engine: EnginePreference = .formant,
    vits_model: ?[]u8 = null,
    vits_speaker_id: u32 = 0,
    interpolation: InterpolationMode = .slerp,
    blends: []BlendComponent = &.{},
    traits: Traits = .{},
    prosody: Prosody = .{},
    formant: FormantFallback = .{},
    fx: FxSpec = .{},
    styles: []StyleOverride = &.{},
    /// Optional embedded Kokoro style vector(s): `[rows * 256]` (rows=1 for custom/cloned, up to 510 for banks).
    style_rows: usize = 0,
    style_vector: []f32 = &.{},
    /// Optional VITS speaker embedding `[dim]`.
    vits_embed: []f32 = &.{},
    /// Optional JSON lexicon override attached to this voice.
    lexicon_json: ?[]u8 = null,
    cloned: bool = false,

    pub fn deinit(self: *Voice, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.name);
        allocator.free(self.description);
        if (self.vits_model) |m| allocator.free(m);
        for (self.blends) |b| allocator.free(@constCast(b.voice_id));
        if (self.blends.len > 0) allocator.free(self.blends);
        for (self.styles) |s| allocator.free(@constCast(s.name));
        if (self.styles.len > 0) allocator.free(self.styles);
        if (self.style_vector.len > 0) allocator.free(self.style_vector);
        if (self.vits_embed.len > 0) allocator.free(self.vits_embed);
        if (self.lexicon_json) |l| allocator.free(l);
        self.* = undefined;
    }

    pub fn cloneAlloc(self: *const Voice, allocator: std.mem.Allocator) !Voice {
        var out = Voice{
            .id = try allocator.dupe(u8, self.id),
            .name = &.{},
            .description = &.{},
            .locale = self.locale,
            .engine = self.engine,
            .fallback_engine = self.fallback_engine,
            .vits_speaker_id = self.vits_speaker_id,
            .interpolation = self.interpolation,
            .traits = self.traits,
            .prosody = self.prosody,
            .formant = self.formant,
            .fx = self.fx,
            .style_rows = self.style_rows,
            .cloned = self.cloned,
        };
        errdefer out.deinit(allocator);

        out.name = try allocator.dupe(u8, self.name);
        out.description = try allocator.dupe(u8, self.description);
        out.vits_model = if (self.vits_model) |m| try allocator.dupe(u8, m) else null;

        if (self.blends.len > 0) {
            const blends = try allocator.alloc(BlendComponent, self.blends.len);
            var inited: usize = 0;
            errdefer {
                for (blends[0..inited]) |b| allocator.free(@constCast(b.voice_id));
                allocator.free(blends);
            }
            for (self.blends, 0..) |b, i| {
                blends[i] = .{ .voice_id = try allocator.dupe(u8, b.voice_id), .weight = b.weight, .prosody_weight = b.prosody_weight };
                inited = i + 1;
            }
            out.blends = blends;
        }
        if (self.styles.len > 0) {
            const styles = try allocator.alloc(StyleOverride, self.styles.len);
            var inited: usize = 0;
            errdefer {
                for (styles[0..inited]) |s| allocator.free(@constCast(s.name));
                allocator.free(styles);
            }
            for (self.styles, 0..) |s, i| {
                styles[i] = .{
                    .name = try allocator.dupe(u8, s.name),
                    .speaking_rate = s.speaking_rate,
                    .pitch_semitones = s.pitch_semitones,
                    .expressiveness = s.expressiveness,
                    .reverb_wet = s.reverb_wet,
                };
                inited = i + 1;
            }
            out.styles = styles;
        }
        out.style_vector = if (self.style_vector.len > 0) try allocator.dupe(f32, self.style_vector) else &.{};
        out.vits_embed = if (self.vits_embed.len > 0) try allocator.dupe(f32, self.vits_embed) else &.{};
        out.lexicon_json = if (self.lexicon_json) |l| try allocator.dupe(u8, l) else null;
        return out;
    }

    /// Resolve the active 256-float style slice for a given phoneme token count `token_len`.
    pub fn styleForLength(self: *const Voice, token_len: usize) ?[]const f32 {
        if (self.style_rows == 0 or self.style_vector.len < style_dim) return null;
        const row = @min(token_len, self.style_rows - 1);
        return self.style_vector[row * style_dim .. (row + 1) * style_dim];
    }

    /// Return true if this voice defines a named delivery style (case-insensitive).
    pub fn hasStyle(self: *const Voice, style_name: []const u8) bool {
        for (self.styles) |st| {
            if (std.ascii.eqlIgnoreCase(st.name, style_name)) return true;
        }
        return false;
    }

    /// Resolve effective prosody with an optional named delivery style (`"commanding"`, `"urgent"`, ...).
    pub fn effectiveProsody(self: *const Voice, style_name: ?[]const u8) struct { prosody: Prosody, expressiveness: f32, reverb_wet: f32 } {
        var p = self.prosody;
        var expr = self.traits.expressiveness;
        var rev_wet = self.fx.reverb_wet;
        if (style_name) |sn| {
            for (self.styles) |st| {
                if (std.ascii.eqlIgnoreCase(st.name, sn)) {
                    if (st.speaking_rate) |r| p.speaking_rate = r;
                    if (st.pitch_semitones) |ps| p.pitch_semitones = ps;
                    if (st.expressiveness) |e| expr = e;
                    if (st.reverb_wet) |rw| rev_wet = rw;
                    break;
                }
            }
        }
        return .{ .prosody = p, .expressiveness = expr, .reverb_wet = rev_wet };
    }
};
