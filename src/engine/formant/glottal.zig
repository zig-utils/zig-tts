//! Parametric Liljencrants-Fant (LF) inspired glottal pulse source with controllable open
//! quotient (`Oq`), spectral tilt (breathiness), aspiration noise, pitch jitter, and shimmer.
const std = @import("std");
const math = std.math;

pub const GlottalParams = struct {
    f0_hz: f32 = 120.0,
    open_quotient: f32 = 0.56, // 0.38 (pressed/tense) .. 0.78 (breathy/airy)
    breathiness: f32 = 0.08, // 0.0 .. 1.0 aspiration noise mix
    jitter: f32 = 0.005, // 0.0 .. 0.04 cycle-to-cycle F0 perturbation
    shimmer: f32 = 0.02, // 0.0 .. 0.12 cycle-to-cycle amplitude perturbation
    spectral_tilt: f32 = 0.45, // low-pass softness on glottal derivative
};

pub const GlottalSource = struct {
    sample_rate: f32,
    phase: f32 = 0.0,
    cycle_f0: f32 = 120.0,
    cycle_amp: f32 = 1.0,
    tilt_state: f32 = 0.0,
    initialized: bool = false,
    prng: std.Random.DefaultPrng,

    pub fn init(sample_rate: u32, seed: u64) GlottalSource {
        return .{
            .sample_rate = @floatFromInt(sample_rate),
            .prng = std.Random.DefaultPrng.init(if (seed == 0) 0x9e37_79b9_7f4a_7c15 else seed),
        };
    }

    pub fn nextNoise(self: *GlottalSource) f32 {
        return self.prng.random().float(f32) * 2.0 - 1.0;
    }

    /// Generate one sample of glottal derivative + modulated aspiration noise.
    pub fn nextSample(self: *GlottalSource, params: GlottalParams) f32 {
        if (params.f0_hz < 30.0) return 0.0;
        if (!self.initialized) {
            self.cycle_f0 = math.clamp(params.f0_hz, 45.0, 600.0);
            self.initialized = true;
        }
        const step = self.cycle_f0 / self.sample_rate;
        self.phase += step;
        if (self.phase >= 1.0) {
            self.phase -= @floor(self.phase);
            const r1 = self.prng.random().float(f32) * 2.0 - 1.0;
            const r2 = self.prng.random().float(f32) * 2.0 - 1.0;
            self.cycle_f0 = math.clamp(params.f0_hz * (1.0 + r1 * params.jitter), 45.0, 600.0);
            self.cycle_amp = math.clamp(1.0 + r2 * params.shimmer, 0.7, 1.3);
        }

        const oq = math.clamp(params.open_quotient, 0.35, 0.85);
        // Smooth Rosenberg-C / LF derivative approximation:
        // Opening phase (0..oq*0.72): positive half-sine flow derivative
        // Closing impulse (oq*0.72..oq): sharp negative excitation peak (primary formant drive)
        // Closed phase (oq..1.0): exponential return to zero
        const tp = oq * 0.72;
        var g: f32 = 0.0;
        if (self.phase < tp) {
            const u = self.phase / tp;
            g = 0.55 * @sin(math.pi * u);
        } else if (self.phase < oq) {
            const u = (self.phase - tp) / @max(oq - tp, 1e-4);
            g = -1.35 * @sin(math.pi * u);
        } else {
            const u = (self.phase - oq) / @max(1.0 - oq, 1e-4);
            g = -0.12 * @exp(-8.0 * u);
        }

        // Apply one-pole spectral tilt filter
        const alpha = math.clamp(params.spectral_tilt, 0.05, 0.92);
        self.tilt_state = alpha * self.tilt_state + (1.0 - alpha) * g;

        // Glottal-modulated aspiration noise (stronger during open phase)
        const asp_env: f32 = if (self.phase < oq) 1.0 else 0.35;
        const asp = self.nextNoise() * params.breathiness * 0.22 * asp_env;

        return self.tilt_state * self.cycle_amp + asp;
    }
};

test "GlottalSource generates bounded periodic excitation" {
    var src = GlottalSource.init(24000, 42);
    var energy: f64 = 0.0;
    for (0..2400) |_| {
        const s = src.nextSample(.{ .f0_hz = 120.0, .breathiness = 0.1 });
        try std.testing.expect(math.isFinite(s));
        try std.testing.expect(@abs(s) < 3.0);
        energy += @as(f64, s) * @as(f64, s);
    }
    try std.testing.expect(energy > 1.0);

    // First cycle must adopt requested F0 immediately rather than defaulting to 120 Hz
    var hi = GlottalSource.init(24000, 7);
    _ = hi.nextSample(.{ .f0_hz = 260.0 });
    try std.testing.expectApproxEqAbs(@as(f32, 260.0), hi.cycle_f0, 1e-3);
}
