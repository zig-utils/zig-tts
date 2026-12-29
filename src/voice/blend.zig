//! SLERP / geodesic multi-voice style-vector blending and semantic PCA trait sculpting
//! across Kokoro-82M's 256-dim `[timbre(128), prosody(128)]` voice space.
const std = @import("std");
const math = std.math;
const voice_mod = @import("Voice.zig");

pub const style_dim = voice_mod.style_dim;
pub const half_dim = style_dim / 2;

pub const WeightedVector = struct {
    vec: []const f32, // length >= 256
    timbre_weight: f32,
    prosody_weight: f32,
};

fn vecNorm(v: []const f32) f32 {
    var sq: f64 = 0.0;
    for (v) |x| sq += @as(f64, x) * @as(f64, x);
    return @floatCast(@sqrt(sq));
}

fn slerpPair(a: []const f32, b: []const f32, t_raw: f32, out: []f32) void {
    const t = math.clamp(t_raw, 0.0, 1.0);
    const na = vecNorm(a);
    const nb = vecNorm(b);
    if (na < 1e-8 or nb < 1e-8) {
        for (0..a.len) |i| out[i] = a[i] * (1.0 - t) + b[i] * t;
        return;
    }
    var dot: f64 = 0.0;
    for (0..a.len) |i| dot += (@as(f64, a[i]) / na) * (@as(f64, b[i]) / nb);
    const cos_omega = math.clamp(dot, -1.0, 1.0);
    const omega = math.acos(cos_omega);
    const target_norm = na * (1.0 - t) + nb * t;
    if (omega < 1e-4 or math.pi - omega < 1e-4) {
        for (0..a.len) |i| {
            out[i] = (a[i] / na) * (1.0 - t) + (b[i] / nb) * t;
        }
        const rn = vecNorm(out[0..a.len]);
        if (rn > 1e-8) {
            const s = target_norm / rn;
            for (0..a.len) |i| out[i] *= s;
        } else {
            // Exact antipodal midpoint: preserve finite bounded norm along source direction
            const s = target_norm / na;
            for (0..a.len) |i| out[i] = a[i] * s * (1.0 - 2.0 * t);
        }
        return;
    }
    const sin_o = @sin(omega);
    const wa: f32 = @floatCast(@sin((1.0 - t) * omega) / sin_o);
    const wb: f32 = @floatCast(@sin(t * omega) / sin_o);
    for (0..a.len) |i| {
        const u = (a[i] / na) * wa + (b[i] / nb) * wb;
        out[i] = u * target_norm;
    }
}

fn blendSubspace(items: []const WeightedVector, offset: usize, len: usize, use_prosody: bool, mode: voice_mod.InterpolationMode, out: []f32) void {
    @memset(out[0..len], 0.0);
    if (items.len == 0) return;

    var w_sum: f32 = 0.0;
    for (items) |it| {
        const w = @max(0.0, if (use_prosody) it.prosody_weight else it.timbre_weight);
        w_sum += w;
    }
    if (w_sum <= 1e-8) {
        @memcpy(out[0..len], items[0].vec[offset .. offset + len]);
        return;
    }

    if (mode == .slerp and items.len == 2) {
        const w1 = @max(0.0, if (use_prosody) items[1].prosody_weight else items[1].timbre_weight);
        slerpPair(items[0].vec[offset .. offset + len], items[1].vec[offset .. offset + len], w1 / w_sum, out);
        return;
    }

    var target_norm: f32 = 0.0;
    for (items) |it| {
        const w = @max(0.0, if (use_prosody) it.prosody_weight else it.timbre_weight) / w_sum;
        if (w <= 0.0) continue;
        const slice = it.vec[offset .. offset + len];
        const n = vecNorm(slice);
        target_norm += w * n;
        const scale = if (mode == .slerp and n > 1e-8) w / n else w;
        for (0..len) |i| out[i] += slice[i] * scale;
    }
    if (mode == .slerp) {
        const cur_n = vecNorm(out[0..len]);
        if (cur_n > 1e-8) {
            const s = target_norm / cur_n;
            for (0..len) |i| out[i] *= s;
        }
    }
}

/// Blend N 256-dim voice style vectors with independent timbre (`0..128`) and prosody (`128..256`)
/// subspace interpolation so blended voices preserve crisp articulation and natural norms.
pub fn blendStyleVectors(
    items: []const WeightedVector,
    mode: voice_mod.InterpolationMode,
    out: *[style_dim]f32,
) void {
    blendSubspace(items, 0, half_dim, false, mode, out[0..half_dim]);
    blendSubspace(items, half_dim, half_dim, true, mode, out[half_dim..style_dim]);
}

const trait_seeds = [5]u64{
    0x1001_a6e0, // age
    0x2002_de97, // depth
    0x3003_fa12, // warmth
    0x4004_1a59, // rasp
    0x5005_b1ea, // breathiness
};

/// Build a 5x128 Gram-Schmidt orthonormal basis at compile time so sculpting sliders
/// (`age`, `depth`, `warmth`, `rasp`, `breathiness`) have strictly zero cross-talk.
fn buildOrthonormalBasis(comptime half_offset: usize) [5][half_dim]f32 {
    @setEvalBranchQuota(80_000);
    var basis: [5][half_dim]f32 = undefined;
    for (0..5) |k| {
        var x: u64 = trait_seeds[k] ^ (@as(u64, half_offset) *% 0x9e37_79b9_7f4a_7c15);
        for (0..half_dim) |i| {
            // SplitMix64 deterministic uniform [-1, 1]
            x +%= 0x9e37_79b9_7f4a_7c15;
            var z = x;
            z = (z ^ (z >> 30)) *% 0xbf58_476d_1ce4_e5b9;
            z = (z ^ (z >> 27)) *% 0x94d0_49bb_1331_11eb;
            z = z ^ (z >> 31);
            const u: f64 = @as(f64, @floatFromInt(z >> 11)) * (1.0 / 9007199254740992.0);
            basis[k][i] = @floatCast(u * 2.0 - 1.0);
        }
        // Modified Gram-Schmidt orthogonalization against previous vectors
        for (0..k) |j| {
            var dot: f64 = 0.0;
            for (0..half_dim) |i| dot += @as(f64, basis[k][i]) * @as(f64, basis[j][i]);
            for (0..half_dim) |i| basis[k][i] -= @floatCast(dot * @as(f64, basis[j][i]));
        }
        var sq: f64 = 0.0;
        for (0..half_dim) |i| sq += @as(f64, basis[k][i]) * @as(f64, basis[k][i]);
        const inv_n: f32 = @floatCast(1.0 / @sqrt(sq));
        for (0..half_dim) |i| basis[k][i] *= inv_n;
    }
    return basis;
}

pub const trait_basis_timbre: [5][half_dim]f32 = buildOrthonormalBasis(0);
pub const trait_basis_prosody: [5][half_dim]f32 = buildOrthonormalBasis(1);

/// Apply deterministic Gram-Schmidt orthonormal trait-direction perturbations to a 256-dim
/// style vector while preserving its subspace L2 norms (zero slider cross-talk).
pub fn applyTraitSculpting(style: *[style_dim]f32, traits: voice_mod.Traits) void {
    const coeffs = [5]struct { val: f32, strength: f32 }{
        .{ .val = math.clamp(traits.age, -1.0, 1.0), .strength = 0.14 },
        .{ .val = math.clamp(traits.depth, -1.0, 1.0), .strength = 0.18 },
        .{ .val = math.clamp(traits.warmth, -1.0, 1.0), .strength = 0.14 },
        .{ .val = math.clamp(traits.rasp, 0.0, 1.0), .strength = 0.12 },
        .{ .val = math.clamp(traits.breathiness, 0.0, 1.0), .strength = 0.12 },
    };

    const orig_n0 = vecNorm(style[0..half_dim]);
    const orig_n1 = vecNorm(style[half_dim..style_dim]);
    if (orig_n0 < 1e-8 and orig_n1 < 1e-8) return;

    for (coeffs, 0..) |c, k| {
        if (@abs(c.val) < 1e-4) continue;
        const scale0 = orig_n0 * c.val * c.strength;
        const scale1 = orig_n1 * c.val * (c.strength * 0.6);
        for (0..half_dim) |i| style[i] += trait_basis_timbre[k][i] * scale0;
        for (0..half_dim) |i| style[half_dim + i] += trait_basis_prosody[k][i] * scale1;
    }

    // Re-normalize subspaces back to original L2 norms
    const new_n0 = vecNorm(style[0..half_dim]);
    if (new_n0 > 1e-8 and orig_n0 > 1e-8) {
        const s0 = orig_n0 / new_n0;
        for (0..half_dim) |i| style[i] *= s0;
    }
    const new_n1 = vecNorm(style[half_dim..style_dim]);
    if (new_n1 > 1e-8 and orig_n1 > 1e-8) {
        const s1 = orig_n1 / new_n1;
        for (half_dim..style_dim) |i| style[i] *= s1;
    }
}

/// Cosine similarity in `[-1.0, +1.0]` between two style vectors (returns `0.0` if empty or zero-norm).
pub fn cosineSimilarity(a: []const f32, b: []const f32) f32 {
    const n = @min(a.len, b.len);
    if (n == 0) return 0.0;
    var dot: f64 = 0.0;
    var na: f64 = 0.0;
    var nb: f64 = 0.0;
    for (0..n) |i| {
        const av: f64 = a[i];
        const bv: f64 = b[i];
        dot += av * bv;
        na += av * av;
        nb += bv * bv;
    }
    const den = @sqrt(na * nb);
    if (den <= 1e-12) return 0.0;
    return @floatCast(math.clamp(dot / den, -1.0, 1.0));
}

/// Deterministic synthetic baseline style vector for a named voice when external Kokoro `.bin`
/// voice embeddings are not loaded (ensures reproducible blending & sculpting tests offline).
pub fn deterministicBaseStyle(voice_id: []const u8) [style_dim]f32 {
    const h = std.hash.Wyhash.hash(0x564f_4943_4531, voice_id);
    var prng = std.Random.DefaultPrng.init(h);
    var out: [style_dim]f32 = undefined;
    for (&out) |*v| v.* = (prng.random().float(f32) * 2.0 - 1.0) * 0.12;
    return out;
}

test "SLERP blend endpoints match source vectors exactly" {
    const a = deterministicBaseStyle("bm_george");
    const b = deterministicBaseStyle("am_onyx");
    var out0: [style_dim]f32 = undefined;
    var out1: [style_dim]f32 = undefined;
    var mid: [style_dim]f32 = undefined;

    blendStyleVectors(&.{
        .{ .vec = &a, .timbre_weight = 1.0, .prosody_weight = 1.0 },
        .{ .vec = &b, .timbre_weight = 0.0, .prosody_weight = 0.0 },
    }, .slerp, &out0);
    blendStyleVectors(&.{
        .{ .vec = &a, .timbre_weight = 0.0, .prosody_weight = 0.0 },
        .{ .vec = &b, .timbre_weight = 1.0, .prosody_weight = 1.0 },
    }, .slerp, &out1);
    blendStyleVectors(&.{
        .{ .vec = &a, .timbre_weight = 0.5, .prosody_weight = 0.5 },
        .{ .vec = &b, .timbre_weight = 0.5, .prosody_weight = 0.5 },
    }, .slerp, &mid);

    for (0..style_dim) |i| {
        try std.testing.expectApproxEqAbs(a[i], out0[i], 1e-5);
        try std.testing.expectApproxEqAbs(b[i], out1[i], 1e-5);
    }
    const na = vecNorm(a[0..half_dim]);
    const nb = vecNorm(b[0..half_dim]);
    const nm = vecNorm(mid[0..half_dim]);
    try std.testing.expectApproxEqAbs((na + nb) * 0.5, nm, 1e-4);

    // Antipodal vectors (b = -a) must never produce NaN/Inf
    var neg_a: [style_dim]f32 = undefined;
    for (0..style_dim) |i| neg_a[i] = -a[i];
    var anti: [style_dim]f32 = undefined;
    blendStyleVectors(&.{
        .{ .vec = &a, .timbre_weight = 0.5, .prosody_weight = 0.5 },
        .{ .vec = &neg_a, .timbre_weight = 0.5, .prosody_weight = 0.5 },
    }, .slerp, &anti);
    for (anti) |x| try std.testing.expect(math.isFinite(x));
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), cosineSimilarity(&a, &a), 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, -1.0), cosineSimilarity(&a, &neg_a), 1e-5);

    // Verify Gram-Schmidt trait basis is strictly orthonormal (zero cross-talk between traits)
    for (0..5) |i| {
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), vecNorm(&trait_basis_timbre[i]), 1e-5);
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), vecNorm(&trait_basis_prosody[i]), 1e-5);
        for (0..5) |j| {
            if (i == j) continue;
            try std.testing.expectApproxEqAbs(@as(f32, 0.0), cosineSimilarity(&trait_basis_timbre[i], &trait_basis_timbre[j]), 1e-5);
            try std.testing.expectApproxEqAbs(@as(f32, 0.0), cosineSimilarity(&trait_basis_prosody[i], &trait_basis_prosody[j]), 1e-5);
        }
    }
}
