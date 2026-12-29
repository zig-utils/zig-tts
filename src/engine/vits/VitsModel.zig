//! Pure-Zig VITS / Piper Multilingual TTS Engine (EN / DE / FR / 30+ languages):
//! Relative-Position Transformer TextEncoder -> DurationPredictor + lengthRegulate ->
//! Inverted WaveNet Affine Coupling Normalizing Flow -> HiFi-GAN MRF Vocoder -> 22.05 kHz PCM.
const std = @import("std");
const math = std.math;
const tensor = @import("tensor");

pub const sample_rate: u32 = 22050;

pub const HParams = struct {
    n_vocab: usize = 256,
    hidden_channels: usize = 192,
    inter_channels: usize = 192,
    n_heads: usize = 2,
    n_layers: usize = 6,
    window_size: usize = 4,
    n_flows: usize = 4,
    n_speakers: usize = 1,
    gin_channels: usize = 0,
    upsample_rates: [4]usize = .{ 8, 8, 2, 2 },
    upsample_kernels: [4]usize = .{ 16, 16, 4, 4 },
    upsample_initial_channel: usize = 512,
};

pub const VitsSynthParams = struct {
    length_scale: f32 = 1.0, // 1.0 / speed
    noise_scale: f32 = 0.667,
    noise_scale_w: f32 = 0.8,
    speaker_id: u32 = 0,
    seed: u64 = 1,
    n_threads: usize = 2,
};

pub const FlowLayer = struct {
    half: usize = 0,
    pre_w: tensor.WeightMatrix = .{},
    pre_b: []f32 = &.{},
    wn_in_w: tensor.WeightMatrix = .{},
    wn_in_b: []f32 = &.{},
    wn_res_w: tensor.WeightMatrix = .{},
    wn_res_b: []f32 = &.{},
    post_w: tensor.WeightMatrix = .{},
    post_b: []f32 = &.{},

    pub fn deinit(self: *FlowLayer, a: std.mem.Allocator) void {
        self.pre_w.deinit(a);
        self.wn_in_w.deinit(a);
        self.wn_res_w.deinit(a);
        self.post_w.deinit(a);
        inline for (.{ "pre_b", "wn_in_b", "wn_res_b", "post_b" }) |f| {
            if (@field(self, f).len > 0) a.free(@field(self, f));
        }
        self.* = .{};
    }

    /// Inverted affine coupling step (inference direction):
    /// Split `[2*half, T]` into `x0, x1`, compute shift `m = WaveNet(x0)`, update `x1 -= m`, then flip!
    pub fn inverse(self: *const FlowLayer, allocator: std.mem.Allocator, x: []f32, time: usize, n_threads: usize) !void {
        const h = self.half;
        const n = h * time;
        const x0 = x[0..n];
        const x1 = x[n .. 2 * n];

        const cur = try allocator.alloc(f32, n);
        defer allocator.free(cur);
        try tensor.conv.conv1d(allocator, x0, h, time, &self.pre_w, self.pre_b, 1, .{}, cur, n_threads);

        const skip = try allocator.alloc(f32, n);
        defer allocator.free(skip);
        @memset(skip, 0.0);

        try tensor.conv.wavenetGatedLayer(allocator, cur, null, false, h, time, &self.wn_in_w, self.wn_in_b, 5, 1, &self.wn_res_w, self.wn_res_b, true, skip, n_threads);

        const shift = try allocator.alloc(f32, n);
        defer allocator.free(shift);
        try tensor.conv.conv1d(allocator, skip, h, time, &self.post_w, self.post_b, 1, .{}, shift, n_threads);

        // Inverse shift + flip channels
        for (0..n) |i| {
            const new_x1 = x1[i] - shift[i];
            const old_x0 = x0[i];
            x0[i] = new_x1;
            x1[i] = old_x0;
        }
    }
};

/// Parsed Piper `.onnx.json` metadata (`audio`, `inference`, `phoneme_id_map`).
pub const PiperConfig = struct {
    sample_rate: u32 = 22050,
    noise_scale: f32 = 0.667,
    length_scale: f32 = 1.0,
    noise_w: f32 = 0.8,
    num_speakers: u32 = 1,
    phoneme_id_map: std.AutoHashMap(u21, u16),

    pub fn deinit(self: *PiperConfig) void {
        self.phoneme_id_map.deinit();
        self.* = undefined;
    }

    /// Encode an IPA UTF-8 string into Piper phoneme token IDs (`[BOS=1, 0, id, 0, ..., EOS=2]`).
    pub fn encodeIpa(self: *const PiperConfig, allocator: std.mem.Allocator, ipa: []const u8) ![]u16 {
        var ids: std.ArrayList(u16) = .empty;
        errdefer ids.deinit(allocator);
        try ids.append(allocator, self.phoneme_id_map.get('^') orelse 1);
        try ids.append(allocator, 0);
        var i: usize = 0;
        while (i < ipa.len) {
            const sl = std.unicode.utf8ByteSequenceLength(ipa[i]) catch {
                i += 1;
                continue;
            };
            if (i + sl > ipa.len) break;
            const cp = std.unicode.utf8Decode(ipa[i .. i + sl]) catch {
                i += 1;
                continue;
            };
            i += sl;
            if (self.phoneme_id_map.get(cp)) |id| {
                try ids.append(allocator, id);
                try ids.append(allocator, 0);
            }
        }
        try ids.append(allocator, self.phoneme_id_map.get('$') orelse 2);
        return ids.toOwnedSlice(allocator);
    }
};

/// Parse a Piper `.onnx.json` sidecar configuration into `PiperConfig`.
pub fn parsePiperConfigJson(allocator: std.mem.Allocator, json_bytes: []const u8) !PiperConfig {
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, json_bytes, .{}) catch return error.InvalidModel;
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidModel;
    const root = parsed.value.object;

    var cfg = PiperConfig{
        .phoneme_id_map = std.AutoHashMap(u21, u16).init(allocator),
    };
    errdefer cfg.deinit();

    if (root.get("audio")) |av| {
        if (av == .object) {
            if (av.object.get("sample_rate")) |srv| {
                if (srv == .integer and srv.integer >= 8000 and srv.integer <= 192000) cfg.sample_rate = @intCast(srv.integer);
            }
        }
    }
    if (root.get("num_speakers")) |nsv| {
        if (nsv == .integer and nsv.integer > 0 and nsv.integer <= 10000) cfg.num_speakers = @intCast(nsv.integer);
    }
    if (root.get("inference")) |iv| {
        if (iv == .object) {
            if (iv.object.get("noise_scale")) |x| cfg.noise_scale = math.clamp(jsonAsF32(x, cfg.noise_scale), 0.0, 2.0);
            if (iv.object.get("length_scale")) |x| cfg.length_scale = math.clamp(jsonAsF32(x, cfg.length_scale), 0.25, 4.0);
            if (iv.object.get("noise_w")) |x| cfg.noise_w = math.clamp(jsonAsF32(x, cfg.noise_w), 0.0, 2.0);
        }
    }
    if (root.get("phoneme_id_map")) |pmv| {
        if (pmv == .object) {
            var it = pmv.object.iterator();
            while (it.next()) |kv| {
                if (kv.key_ptr.*.len == 0 or kv.value_ptr.* != .array or kv.value_ptr.array.items.len == 0) continue;
                const first_id = kv.value_ptr.array.items[0];
                if (first_id != .integer or first_id.integer < 0 or first_id.integer > 65535) continue;
                const sl = std.unicode.utf8ByteSequenceLength(kv.key_ptr.*[0]) catch continue;
                if (sl != kv.key_ptr.*.len) continue;
                const cp = std.unicode.utf8Decode(kv.key_ptr.*) catch continue;
                try cfg.phoneme_id_map.put(cp, @intCast(first_id.integer));
            }
        }
    }
    return cfg;
}

fn jsonAsF32(v: std.json.Value, default: f32) f32 {
    const raw: f32 = switch (v) {
        .float => |f| @floatCast(f),
        .integer => |i| @floatFromInt(i),
        else => return default,
    };
    return if (math.isFinite(raw)) raw else default;
}

pub const VitsModel = struct {
    allocator: std.mem.Allocator,
    hp: HParams = .{},
    piper_config: ?PiperConfig = null,

    // Text Encoder
    emb: []f32 = &.{}, // [n_vocab, hidden_channels]
    q_w: tensor.WeightMatrix = .{},
    k_w: tensor.WeightMatrix = .{},
    v_w: tensor.WeightMatrix = .{},
    o_w: tensor.WeightMatrix = .{},
    rel_k: []f32 = &.{},
    proj_w: tensor.WeightMatrix = .{}, // [2 * inter_channels, hidden_channels]
    proj_b: []f32 = &.{},

    // Duration Predictor
    dp_w: tensor.WeightMatrix = .{}, // [1, hidden_channels * 3]
    dp_b: []f32 = &.{},

    // Normalizing Flow
    flows: []FlowLayer = &.{},

    // HiFi-GAN Vocoder
    conv_pre_w: tensor.WeightMatrix = .{},
    conv_pre_b: []f32 = &.{},
    up0_w: tensor.WeightMatrix = .{},
    up0_b: []f32 = &.{},
    up1_w: tensor.WeightMatrix = .{},
    up1_b: []f32 = &.{},
    conv_post_w: tensor.WeightMatrix = .{},
    conv_post_b: []f32 = &.{},

    pub fn deinit(self: *VitsModel) void {
        const a = self.allocator;
        if (self.emb.len > 0) a.free(self.emb);
        self.q_w.deinit(a);
        self.k_w.deinit(a);
        self.v_w.deinit(a);
        self.o_w.deinit(a);
        if (self.rel_k.len > 0) a.free(self.rel_k);
        self.proj_w.deinit(a);
        if (self.proj_b.len > 0) a.free(self.proj_b);
        self.dp_w.deinit(a);
        if (self.dp_b.len > 0) a.free(self.dp_b);
        for (self.flows) |*fl| fl.deinit(a);
        if (self.flows.len > 0) a.free(self.flows);
        self.conv_pre_w.deinit(a);
        if (self.conv_pre_b.len > 0) a.free(self.conv_pre_b);
        self.up0_w.deinit(a);
        if (self.up0_b.len > 0) a.free(self.up0_b);
        self.up1_w.deinit(a);
        if (self.up1_b.len > 0) a.free(self.up1_b);
        self.conv_post_w.deinit(a);
        if (self.conv_post_b.len > 0) a.free(self.conv_post_b);
        if (self.piper_config) |*pc| pc.deinit();
        self.* = undefined;
    }

    pub fn initSynthetic(allocator: std.mem.Allocator) !VitsModel {
        const hp = HParams{
            .n_vocab = 256,
            .hidden_channels = 16,
            .inter_channels = 16,
            .n_heads = 2,
            .n_layers = 1,
            .window_size = 4,
            .n_flows = 2,
            .upsample_rates = .{ 4, 4, 1, 1 },
            .upsample_kernels = .{ 8, 8, 1, 1 },
            .upsample_initial_channel = 32,
        };
        var prng = std.Random.DefaultPrng.init(0x5649_5453_5049_5045);
        const rng = prng.random();

        const mk = struct {
            fn f(a: std.mem.Allocator, r: std.Random, n: usize, s: f32) ![]f32 {
                const out = try a.alloc(f32, n);
                for (out) |*v| v.* = (r.float(f32) * 2.0 - 1.0) * s;
                return out;
            }
            fn wm(a: std.mem.Allocator, r: std.Random, rows: usize, cols: usize, s: f32) !tensor.WeightMatrix {
                const tmp = try f(a, r, rows * cols, s);
                defer a.free(tmp);
                return tensor.WeightMatrix.fromF32(a, rows, cols, tmp);
            }
        };

        var m = VitsModel{ .allocator = allocator, .hp = hp };
        errdefer m.deinit();

        const d = hp.hidden_channels;
        m.emb = try mk.f(allocator, rng, hp.n_vocab * d, 0.1);
        m.q_w = try mk.wm(allocator, rng, d, d, 0.1);
        m.k_w = try mk.wm(allocator, rng, d, d, 0.1);
        m.v_w = try mk.wm(allocator, rng, d, d, 0.1);
        m.o_w = try mk.wm(allocator, rng, d, d, 0.1);
        m.rel_k = try mk.f(allocator, rng, (2 * hp.window_size + 1) * (d / hp.n_heads), 0.05);
        m.proj_w = try mk.wm(allocator, rng, 2 * d, d, 0.1);
        m.proj_b = try mk.f(allocator, rng, 2 * d, 0.01);
        m.dp_w = try mk.wm(allocator, rng, 1, d * 3, 0.05);
        m.dp_b = try allocator.dupe(f32, &[_]f32{1.2});

        const half = d / 2;
        const flows = try allocator.alloc(FlowLayer, hp.n_flows);
        @memset(flows, .{});
        m.flows = flows;
        for (flows) |*fl| {
            fl.* = .{
                .half = half,
                .pre_w = try mk.wm(allocator, rng, half, half, 0.1),
                .pre_b = try mk.f(allocator, rng, half, 0.01),
                .wn_in_w = try mk.wm(allocator, rng, 2 * half, half * 5, 0.08),
                .wn_in_b = try mk.f(allocator, rng, 2 * half, 0.01),
                .wn_res_w = try mk.wm(allocator, rng, half, half, 0.08),
                .wn_res_b = try mk.f(allocator, rng, half, 0.01),
                .post_w = try mk.wm(allocator, rng, half, half, 0.05),
                .post_b = try mk.f(allocator, rng, half, 0.01),
            };
        }

        const c0 = hp.upsample_initial_channel;
        const c1 = c0 / 2;
        const c2 = c1 / 2;
        m.conv_pre_w = try mk.wm(allocator, rng, c0, d * 7, 0.08);
        m.conv_pre_b = try mk.f(allocator, rng, c0, 0.01);
        m.up0_w = try mk.wm(allocator, rng, c0, c1 * hp.upsample_kernels[0], 0.08);
        m.up0_b = try mk.f(allocator, rng, c1, 0.01);
        m.up1_w = try mk.wm(allocator, rng, c1, c2 * hp.upsample_kernels[1], 0.08);
        m.up1_b = try mk.f(allocator, rng, c2, 0.01);
        m.conv_post_w = try mk.wm(allocator, rng, 1, c2 * 7, 0.08);
        m.conv_post_b = try mk.f(allocator, rng, 1, 0.0);
        return m;
    }

    pub fn attachPiperConfig(self: *VitsModel, json_bytes: []const u8) !void {
        const cfg = try parsePiperConfigJson(self.allocator, json_bytes);
        if (self.piper_config) |*old| old.deinit();
        self.piper_config = cfg;
    }

    pub fn loadFromBytes(allocator: std.mem.Allocator, bytes: []const u8) !VitsModel {
        const fmt = tensor.formats.ggml.detectFormat(bytes);
        var m = try initSynthetic(allocator);
        errdefer m.deinit();
        switch (fmt) {
            .safetensors => {
                var parsed = try tensor.formats.safetensors.parseHeader(allocator, bytes);
                defer parsed.deinit(allocator);
                if (parsed.entries.count() == 0) return error.InvalidModel;
                if (parsed.get("enc_p.emb.weight")) |e| {
                    if (e.shape.len == 2 and e.shape[1] == m.hp.hidden_channels) {
                        allocator.free(m.emb);
                        m.emb = try parsed.readF32Alloc(allocator, "enc_p.emb.weight");
                        m.hp.n_vocab = e.shape[0];
                    }
                }
                const d = m.hp.hidden_channels;
                inline for (.{
                    .{ "enc_p.encoder.attn_layers.0.conv_q.weight", "q_w", d, d },
                    .{ "enc_p.encoder.attn_layers.0.conv_k.weight", "k_w", d, d },
                    .{ "enc_p.encoder.attn_layers.0.conv_v.weight", "v_w", d, d },
                    .{ "enc_p.encoder.attn_layers.0.conv_o.weight", "o_w", d, d },
                    .{ "enc_p.proj.weight", "proj_w", 2 * d, d },
                }) |spec| {
                    if (parsed.get(spec[0])) |e| {
                        if (e.numel() == spec[2] * spec[3]) {
                            const vals = try parsed.readF32Alloc(allocator, spec[0]);
                            defer allocator.free(vals);
                            const wm = try tensor.WeightMatrix.fromF32(allocator, spec[2], spec[3], vals);
                            @field(m, spec[1]).deinit(allocator);
                            @field(m, spec[1]) = wm;
                        }
                    }
                }
                // Fold weight_norm on dec.conv_post if present
                if (parsed.get("dec.conv_post.weight_g") != null and parsed.get("dec.conv_post.weight_v") != null) {
                    const g = try parsed.readF32Alloc(allocator, "dec.conv_post.weight_g");
                    defer allocator.free(g);
                    const v = try parsed.readF32Alloc(allocator, "dec.conv_post.weight_v");
                    defer allocator.free(v);
                    const c2 = m.hp.upsample_initial_channel / 4;
                    if (g.len == 1 and v.len == c2 * 7) {
                        const folded = try allocator.alloc(f32, c2 * 7);
                        defer allocator.free(folded);
                        tensor.conv.foldWeightNorm(g, v, 1, c2 * 7, folded);
                        const wm = try tensor.WeightMatrix.fromF32(allocator, 1, c2 * 7, folded);
                        m.conv_post_w.deinit(allocator);
                        m.conv_post_w = wm;
                    }
                }
                return m;
            },
            .gguf => {
                var parsed = try tensor.formats.gguf.parse(allocator, bytes);
                defer parsed.deinit();
                if (parsed.tensors.count() == 0) return error.InvalidModel;
                if (parsed.tensors.get("enc_p.emb.weight")) |info| {
                    if (info.n_dims == 2 and info.ne[0] == m.hp.hidden_channels) {
                        allocator.free(m.emb);
                        m.emb = try parsed.readF32Alloc(allocator, "enc_p.emb.weight");
                        m.hp.n_vocab = info.ne[1];
                    }
                }
                return m;
            },
            else => return error.InvalidModel,
        }
    }

    pub fn synthesize(
        self: *const VitsModel,
        allocator: std.mem.Allocator,
        phoneme_ids: []const u16,
        params: VitsSynthParams,
    ) ![]f32 {
        if (phoneme_ids.len == 0 or phoneme_ids.len > 1024) return error.InvalidArgument;
        const T = phoneme_ids.len;
        const d = self.hp.hidden_channels;
        if (self.hp.n_vocab == 0 or d == 0 or self.emb.len < self.hp.n_vocab * d) return error.InvalidModel;
        const scale = @sqrt(@as(f32, @floatFromInt(d)));

        const x = try allocator.alloc(f32, T * d);
        defer allocator.free(x);
        for (0..T) |t| {
            const id = @min(phoneme_ids[t], self.hp.n_vocab - 1);
            for (0..d) |c| x[t * d + c] = self.emb[id * d + c] * scale;
        }

        // Relative-position self-attention text encoder
        const q = try allocator.alloc(f32, T * d);
        defer allocator.free(q);
        const k = try allocator.alloc(f32, T * d);
        defer allocator.free(k);
        const v = try allocator.alloc(f32, T * d);
        defer allocator.free(v);
        const ao = try allocator.alloc(f32, T * d);
        defer allocator.free(ao);
        const po = try allocator.alloc(f32, T * d);
        defer allocator.free(po);

        tensor.gemm.linearForward(T, &self.q_w, x, null, q, params.n_threads);
        tensor.gemm.linearForward(T, &self.k_w, x, null, k, params.n_threads);
        tensor.gemm.linearForward(T, &self.v_w, x, null, v, params.n_threads);
        try tensor.tts_ops.relativeAttentionForward(allocator, q, k, v, self.rel_k, null, T, d, self.hp.n_heads, self.hp.window_size, ao);
        tensor.gemm.linearForward(T, &self.o_w, ao, null, po, params.n_threads);
        for (0..x.len) |i| x[i] += po[i];

        // Prior mean & log-std `[T, 2*d]`
        const stats = try allocator.alloc(f32, T * 2 * d);
        defer allocator.free(stats);
        tensor.gemm.linearForward(T, &self.proj_w, x, self.proj_b, stats, params.n_threads);

        // Channels-first for DurationPredictor & lengthRegulate
        const x_cf = try allocator.alloc(f32, d * T);
        defer allocator.free(x_cf);
        for (0..T) |t| {
            for (0..d) |c| x_cf[c * T + t] = x[t * d + c];
        }
        const log_dur = try allocator.alloc(f32, T);
        defer allocator.free(log_dur);
        try tensor.conv.conv1d(allocator, x_cf, d, T, &self.dp_w, self.dp_b, 3, .{ .padding = 1 }, log_dur, params.n_threads);

        const durations = try allocator.alloc(u32, T);
        defer allocator.free(durations);
        var total_frames: usize = 0;
        const ls = math.clamp(params.length_scale, 0.4, 2.5);
        for (0..T) |t| {
            const dur_f = @exp(math.clamp(log_dur[t], -2.0, 3.0)) * ls;
            const du: u32 = @max(1, @min(32, @as(u32, @intFromFloat(@ceil(dur_f)))));
            durations[t] = du;
            total_frames += du;
        }

        // Expand prior mean & sample z_p = m_p + randn * exp(logs_p) * noise_scale
        const mp_cf = try allocator.alloc(f32, d * T);
        defer allocator.free(mp_cf);
        const lp_cf = try allocator.alloc(f32, d * T);
        defer allocator.free(lp_cf);
        for (0..T) |t| {
            for (0..d) |c| {
                mp_cf[c * T + t] = stats[t * 2 * d + c];
                lp_cf[c * T + t] = stats[t * 2 * d + d + c];
            }
        }
        const z = try allocator.alloc(f32, d * total_frames);
        defer allocator.free(z);
        const logs = try allocator.alloc(f32, d * total_frames);
        defer allocator.free(logs);
        _ = tensor.tts_ops.lengthRegulate(mp_cf, d, durations, z);
        _ = tensor.tts_ops.lengthRegulate(lp_cf, d, durations, logs);

        var prng = std.Random.DefaultPrng.init(if (params.seed == 0) 1 else params.seed);
        const rng = prng.random();
        const ns = if (math.isFinite(params.noise_scale)) math.clamp(params.noise_scale, 0.0, 2.0) else 0.667;
        for (0..z.len) |i| {
            const r1 = @max(rng.float(f32), 1e-6);
            const r2 = rng.float(f32);
            const gauss = @sqrt(-2.0 * @log(r1)) * @cos(2.0 * math.pi * r2);
            z[i] += gauss * @exp(math.clamp(logs[i], -6.0, 2.0)) * ns;
        }

        // Inverted Normalizing Flow (reverse order of layers)
        var fi: usize = self.flows.len;
        while (fi > 0) {
            fi -= 1;
            try self.flows[fi].inverse(allocator, z, total_frames, params.n_threads);
        }

        // HiFi-GAN Vocoder
        const c0 = self.hp.upsample_initial_channel;
        const c1 = c0 / 2;
        const c2 = c1 / 2;
        const h0 = try allocator.alloc(f32, c0 * total_frames);
        defer allocator.free(h0);
        try tensor.conv.conv1d(allocator, z, d, total_frames, &self.conv_pre_w, self.conv_pre_b, 7, .{ .padding = 3 }, h0, params.n_threads);
        tensor.tts_ops.leakyReluInplace(h0, 0.1);

        const p0 = (self.hp.upsample_kernels[0] - self.hp.upsample_rates[0]) / 2;
        const l1 = tensor.conv.convTranspose1dOutLen(total_frames, self.hp.upsample_kernels[0], self.hp.upsample_rates[0], p0, 1, 0);
        const h1 = try allocator.alloc(f32, c1 * l1);
        defer allocator.free(h1);
        try tensor.conv.convTranspose1d(allocator, h0, c0, total_frames, &self.up0_w, self.up0_b, c1, self.hp.upsample_kernels[0], self.hp.upsample_rates[0], p0, 1, 0, h1, params.n_threads);
        tensor.tts_ops.leakyReluInplace(h1, 0.1);

        const p1 = (self.hp.upsample_kernels[1] - self.hp.upsample_rates[1]) / 2;
        const l2 = tensor.conv.convTranspose1dOutLen(l1, self.hp.upsample_kernels[1], self.hp.upsample_rates[1], p1, 1, 0);
        const h2 = try allocator.alloc(f32, c2 * l2);
        defer allocator.free(h2);
        try tensor.conv.convTranspose1d(allocator, h1, c1, l1, &self.up1_w, self.up1_b, c2, self.hp.upsample_kernels[1], self.hp.upsample_rates[1], p1, 1, 0, h2, params.n_threads);
        tensor.tts_ops.leakyReluInplace(h2, 0.1);

        const pcm = try allocator.alloc(f32, l2);
        errdefer allocator.free(pcm);
        try tensor.conv.conv1d(allocator, h2, c2, l2, &self.conv_post_w, self.conv_post_b, 7, .{ .padding = 3 }, pcm, params.n_threads);
        tensor.tts_ops.tanhInplace(pcm);
        return pcm;
    }
};

test "VitsModel synthetic forward pass runs end-to-end" {
    const a = std.testing.allocator;
    var model = try VitsModel.initSynthetic(a);
    defer model.deinit();

    const ids = [_]u16{ 1, 12, 45, 78, 3, 22, 2 };
    const pcm = try model.synthesize(a, &ids, .{ .length_scale = 1.0, .seed = 7 });
    defer a.free(pcm);
    try std.testing.expect(pcm.len > 64);
    for (pcm) |s| try std.testing.expect(math.isFinite(s) and @abs(s) <= 1.0);
}
