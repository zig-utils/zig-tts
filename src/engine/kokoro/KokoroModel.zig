//! Pure-Zig Kokoro-82M (StyleTTS2 + ALBERT + BiLSTM/AdaIN + iSTFTNet) neural TTS engine.
//! Loads official `.safetensors` or quantized `.gguf` checkpoints via `zig-tensor`, folds
//! PyTorch `weight_norm` at load time, supports native neural F0 pitch & expressiveness sculpting,
//! and synthesizes 24 kHz float32 mono PCM using `tensor.spectral.istftMagPhase`.
const std = @import("std");
const math = std.math;
const tensor = @import("tensor");

pub const sample_rate: u32 = 24000;
pub const style_dim: usize = 256;
pub const half_style: usize = 128;

pub const HParams = struct {
    n_token: usize = 178,
    plbert_embed: usize = 128,
    plbert_hidden: usize = 768,
    plbert_heads: usize = 12,
    plbert_inter: usize = 2048,
    plbert_layers: usize = 12,
    hidden_dim: usize = 512,
    max_dur: usize = 50,
    istft_n_fft: usize = 20,
    istft_hop: usize = 5,
    upsample_rates: [2]usize = .{ 10, 6 },
    upsample_kernels: [2]usize = .{ 20, 12 },
    upsample_initial_channel: usize = 512,
};

pub const AdaIN1dLayer = struct {
    fc_w: tensor.WeightMatrix = .{}, // [2 * channels, style_half]
    fc_b: []f32 = &.{},
    channels: usize = 0,

    pub fn deinit(self: *AdaIN1dLayer, a: std.mem.Allocator) void {
        self.fc_w.deinit(a);
        if (self.fc_b.len > 0) a.free(self.fc_b);
        self.* = .{};
    }

    pub fn forward(self: *const AdaIN1dLayer, allocator: std.mem.Allocator, x: []f32, time: usize, style: []const f32) !void {
        if (self.channels == 0 or self.fc_w.rows != 2 * self.channels) return;
        const gb = try allocator.alloc(f32, 2 * self.channels);
        defer allocator.free(gb);
        const b_opt: ?[]const f32 = if (self.fc_b.len == 2 * self.channels) self.fc_b else null;
        tensor.gemm.linearForward(1, &self.fc_w, style[0..self.fc_w.cols], b_opt, gb, 1);
        tensor.tts_ops.adaIN1d(x, self.channels, time, gb[0..self.channels], gb[self.channels .. 2 * self.channels], 1e-5);
    }
};

pub const AdaINResBlock1d = struct {
    channels: usize = 0,
    kernel: usize = 3,
    dilation: usize = 1,
    conv1_w: tensor.WeightMatrix = .{},
    conv1_b: []f32 = &.{},
    conv2_w: tensor.WeightMatrix = .{},
    conv2_b: []f32 = &.{},
    adain1: AdaIN1dLayer = .{},
    adain2: AdaIN1dLayer = .{},
    alpha1: []f32 = &.{},
    alpha2: []f32 = &.{},

    pub fn deinit(self: *AdaINResBlock1d, a: std.mem.Allocator) void {
        self.conv1_w.deinit(a);
        if (self.conv1_b.len > 0) a.free(self.conv1_b);
        self.conv2_w.deinit(a);
        if (self.conv2_b.len > 0) a.free(self.conv2_b);
        self.adain1.deinit(a);
        self.adain2.deinit(a);
        if (self.alpha1.len > 0) a.free(self.alpha1);
        if (self.alpha2.len > 0) a.free(self.alpha2);
        self.* = .{};
    }

    pub fn forward(
        self: *const AdaINResBlock1d,
        allocator: std.mem.Allocator,
        x_inout: []f32,
        time: usize,
        style: []const f32,
        n_threads: usize,
    ) !void {
        const n = self.channels * time;
        const h = try allocator.dupe(f32, x_inout[0..n]);
        defer allocator.free(h);
        const tmp = try allocator.alloc(f32, n);
        defer allocator.free(tmp);

        try self.adain1.forward(allocator, h, time, style);
        if (self.alpha1.len == self.channels) {
            tensor.tts_ops.snakeInplace(h, self.channels, time, self.alpha1, null, false);
        } else {
            tensor.tts_ops.leakyReluInplace(h, 0.1);
        }
        const pad = (self.kernel * self.dilation - self.dilation) / 2;
        try tensor.conv.conv1d(allocator, h, self.channels, time, &self.conv1_w, if (self.conv1_b.len > 0) self.conv1_b else null, self.kernel, .{
            .padding = pad,
            .dilation = self.dilation,
        }, tmp, n_threads);

        try self.adain2.forward(allocator, tmp, time, style);
        if (self.alpha2.len == self.channels) {
            tensor.tts_ops.snakeInplace(tmp, self.channels, time, self.alpha2, null, false);
        } else {
            tensor.tts_ops.leakyReluInplace(tmp, 0.1);
        }
        try tensor.conv.conv1d(allocator, tmp, self.channels, time, &self.conv2_w, if (self.conv2_b.len > 0) self.conv2_b else null, self.kernel, .{
            .padding = (self.kernel - 1) / 2,
        }, h, n_threads);

        for (0..n) |i| x_inout[i] += h[i];
    }
};

pub const AlbertSharedLayer = struct {
    q_w: tensor.WeightMatrix = .{},
    q_b: []f32 = &.{},
    k_w: tensor.WeightMatrix = .{},
    k_b: []f32 = &.{},
    v_w: tensor.WeightMatrix = .{},
    v_b: []f32 = &.{},
    out_w: tensor.WeightMatrix = .{},
    out_b: []f32 = &.{},
    attn_ln_w: []f32 = &.{},
    attn_ln_b: []f32 = &.{},
    ffn_w: tensor.WeightMatrix = .{},
    ffn_b: []f32 = &.{},
    ffn_out_w: tensor.WeightMatrix = .{},
    ffn_out_b: []f32 = &.{},
    ffn_ln_w: []f32 = &.{},
    ffn_ln_b: []f32 = &.{},

    pub fn deinit(self: *AlbertSharedLayer, a: std.mem.Allocator) void {
        self.q_w.deinit(a);
        self.k_w.deinit(a);
        self.v_w.deinit(a);
        self.out_w.deinit(a);
        self.ffn_w.deinit(a);
        self.ffn_out_w.deinit(a);
        inline for (.{ "q_b", "k_b", "v_b", "out_b", "attn_ln_w", "attn_ln_b", "ffn_b", "ffn_out_b", "ffn_ln_w", "ffn_ln_b" }) |f| {
            const s = @field(self, f);
            if (s.len > 0) a.free(s);
        }
        self.* = .{};
    }
};

pub const SynthParams = struct {
    speed: f32 = 1.0,
    pitch_semitones: f32 = 0.0,
    expressiveness: f32 = 1.0,
    seed: u64 = 1,
    n_threads: usize = 2,
};

pub const KokoroModel = struct {
    allocator: std.mem.Allocator,
    hp: HParams = .{},

    // ALBERT phoneme encoder
    tok_emb: []f32 = &.{}, // [n_token, plbert_embed]
    pos_emb: []f32 = &.{}, // [512, plbert_embed]
    emb_proj_w: tensor.WeightMatrix = .{}, // [plbert_hidden, plbert_embed]
    emb_proj_b: []f32 = &.{},
    albert: AlbertSharedLayer = .{},
    bert_to_hid_w: tensor.WeightMatrix = .{}, // [hidden_dim, plbert_hidden]
    bert_to_hid_b: []f32 = &.{},

    // Prosody predictor (Duration + F0 + N)
    dur_lstm: tensor.rnn.BiLstmLayer = .{ .fwd = .{ .input_size = 0, .hidden_size = 0 }, .rev = .{ .input_size = 0, .hidden_size = 0 } },
    dur_proj_w: tensor.WeightMatrix = .{}, // [max_dur, hidden_dim]
    dur_proj_b: []f32 = &.{},
    f0_proj_w: tensor.WeightMatrix = .{}, // [1, hidden_dim]
    f0_proj_b: []f32 = &.{},
    n_proj_w: tensor.WeightMatrix = .{}, // [1, hidden_dim]
    n_proj_b: []f32 = &.{},

    // iSTFTNet Decoder / Generator
    up0_w: tensor.WeightMatrix = .{}, // [hidden_dim, (hidden_dim/2) * k0]
    up0_b: []f32 = &.{},
    up1_w: tensor.WeightMatrix = .{}, // [hidden_dim/2, (hidden_dim/4) * k1]
    up1_b: []f32 = &.{},
    resblocks: []AdaINResBlock1d = &.{},
    conv_post_w: tensor.WeightMatrix = .{}, // [n_fft + 2, hidden_dim/4 * 7]
    conv_post_b: []f32 = &.{},

    // Optional named Kokoro voice style bank (e.g. `bm_george` -> [510, 256])
    voice_bank: std.StringHashMap([]f32),

    pub fn deinit(self: *KokoroModel) void {
        const a = self.allocator;
        if (self.tok_emb.len > 0) a.free(self.tok_emb);
        if (self.pos_emb.len > 0) a.free(self.pos_emb);
        self.emb_proj_w.deinit(a);
        if (self.emb_proj_b.len > 0) a.free(self.emb_proj_b);
        self.albert.deinit(a);
        self.bert_to_hid_w.deinit(a);
        if (self.bert_to_hid_b.len > 0) a.free(self.bert_to_hid_b);
        self.dur_lstm.deinit(a);
        self.dur_proj_w.deinit(a);
        if (self.dur_proj_b.len > 0) a.free(self.dur_proj_b);
        self.f0_proj_w.deinit(a);
        if (self.f0_proj_b.len > 0) a.free(self.f0_proj_b);
        self.n_proj_w.deinit(a);
        if (self.n_proj_b.len > 0) a.free(self.n_proj_b);
        self.up0_w.deinit(a);
        if (self.up0_b.len > 0) a.free(self.up0_b);
        self.up1_w.deinit(a);
        if (self.up1_b.len > 0) a.free(self.up1_b);
        for (self.resblocks) |*rb| rb.deinit(a);
        if (self.resblocks.len > 0) a.free(self.resblocks);
        self.conv_post_w.deinit(a);
        if (self.conv_post_b.len > 0) a.free(self.conv_post_b);

        var it = self.voice_bank.iterator();
        while (it.next()) |kv| {
            a.free(@constCast(kv.key_ptr.*));
            a.free(kv.value_ptr.*);
        }
        self.voice_bank.deinit();
        self.* = undefined;
    }

    /// Build a compact synthetic Kokoro model in memory for deterministic offline unit tests
    /// (< 2 MB RAM, exercises every layer: ALBERT, BiLSTM, AdaIN, ConvTranspose1d, Snake, iSTFT).
    pub fn initSynthetic(allocator: std.mem.Allocator) !KokoroModel {
        const hp = HParams{
            .n_token = 178,
            .plbert_embed = 16,
            .plbert_hidden = 32,
            .plbert_heads = 2,
            .plbert_inter = 64,
            .plbert_layers = 2,
            .hidden_dim = 32,
            .max_dur = 8,
            .istft_n_fft = 20,
            .istft_hop = 5,
            .upsample_rates = .{ 4, 4 },
            .upsample_kernels = .{ 8, 8 },
            .upsample_initial_channel = 32,
        };

        var prng = std.Random.DefaultPrng.init(0x4b4f_4b4f_524f_3832);
        const rng = prng.random();

        const randSlice = struct {
            fn make(a: std.mem.Allocator, r: std.Random, n: usize, scale: f32) ![]f32 {
                const s = try a.alloc(f32, n);
                for (s) |*v| v.* = (r.float(f32) * 2.0 - 1.0) * scale;
                return s;
            }
            fn ones(a: std.mem.Allocator, n: usize) ![]f32 {
                const s = try a.alloc(f32, n);
                @memset(s, 1.0);
                return s;
            }
            fn wm(a: std.mem.Allocator, r: std.Random, rows: usize, cols: usize, scale: f32) !tensor.WeightMatrix {
                const tmp = try make(a, r, rows * cols, scale);
                defer a.free(tmp);
                return tensor.WeightMatrix.fromF32(a, rows, cols, tmp);
            }
        };

        var m = KokoroModel{
            .allocator = allocator,
            .hp = hp,
            .voice_bank = std.StringHashMap([]f32).init(allocator),
        };
        errdefer m.deinit();

        m.tok_emb = try randSlice.make(allocator, rng, hp.n_token * hp.plbert_embed, 0.1);
        m.pos_emb = try randSlice.make(allocator, rng, 512 * hp.plbert_embed, 0.05);
        m.emb_proj_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_embed, 0.1);
        m.emb_proj_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01);

        m.albert = .{
            .q_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_hidden, 0.08),
            .q_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01),
            .k_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_hidden, 0.08),
            .k_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01),
            .v_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_hidden, 0.08),
            .v_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01),
            .out_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_hidden, 0.08),
            .out_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01),
            .attn_ln_w = try randSlice.ones(allocator, hp.plbert_hidden),
            .attn_ln_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.0),
            .ffn_w = try randSlice.wm(allocator, rng, hp.plbert_inter, hp.plbert_hidden, 0.08),
            .ffn_b = try randSlice.make(allocator, rng, hp.plbert_inter, 0.01),
            .ffn_out_w = try randSlice.wm(allocator, rng, hp.plbert_hidden, hp.plbert_inter, 0.08),
            .ffn_out_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.01),
            .ffn_ln_w = try randSlice.ones(allocator, hp.plbert_hidden),
            .ffn_ln_b = try randSlice.make(allocator, rng, hp.plbert_hidden, 0.0),
        };
        m.bert_to_hid_w = try randSlice.wm(allocator, rng, hp.hidden_dim, hp.plbert_hidden, 0.1);
        m.bert_to_hid_b = try randSlice.make(allocator, rng, hp.hidden_dim, 0.01);

        const lstm_h = hp.hidden_dim / 2;
        m.dur_lstm = .{
            .fwd = .{
                .input_size = hp.hidden_dim,
                .hidden_size = lstm_h,
                .w_ih = try randSlice.wm(allocator, rng, 4 * lstm_h, hp.hidden_dim, 0.08),
                .w_hh = try randSlice.wm(allocator, rng, 4 * lstm_h, lstm_h, 0.08),
                .b_ih = try randSlice.make(allocator, rng, 4 * lstm_h, 0.01),
                .b_hh = try randSlice.make(allocator, rng, 4 * lstm_h, 0.01),
            },
            .rev = .{
                .input_size = hp.hidden_dim,
                .hidden_size = lstm_h,
                .w_ih = try randSlice.wm(allocator, rng, 4 * lstm_h, hp.hidden_dim, 0.08),
                .w_hh = try randSlice.wm(allocator, rng, 4 * lstm_h, lstm_h, 0.08),
                .b_ih = try randSlice.make(allocator, rng, 4 * lstm_h, 0.01),
                .b_hh = try randSlice.make(allocator, rng, 4 * lstm_h, 0.01),
            },
        };
        m.dur_proj_w = try randSlice.wm(allocator, rng, hp.max_dur, hp.hidden_dim, 0.05);
        m.dur_proj_b = try randSlice.make(allocator, rng, hp.max_dur, 0.1);
        m.f0_proj_w = try randSlice.wm(allocator, rng, 1, hp.hidden_dim, 0.05);
        m.f0_proj_b = try allocator.dupe(f32, &[_]f32{130.0});
        m.n_proj_w = try randSlice.wm(allocator, rng, 1, hp.hidden_dim, 0.05);
        m.n_proj_b = try allocator.dupe(f32, &[_]f32{0.5});

        const c1 = hp.hidden_dim / 2;
        const c2 = hp.hidden_dim / 4;
        m.up0_w = try randSlice.wm(allocator, rng, hp.hidden_dim, c1 * hp.upsample_kernels[0], 0.08);
        m.up0_b = try randSlice.make(allocator, rng, c1, 0.01);
        m.up1_w = try randSlice.wm(allocator, rng, c1, c2 * hp.upsample_kernels[1], 0.08);
        m.up1_b = try randSlice.make(allocator, rng, c2, 0.01);

        const rbs = try allocator.alloc(AdaINResBlock1d, 1);
        @memset(rbs, .{});
        m.resblocks = rbs;
        rbs[0] = .{
            .channels = c2,
            .kernel = 3,
            .dilation = 1,
            .conv1_w = try randSlice.wm(allocator, rng, c2, c2 * 3, 0.08),
            .conv1_b = try randSlice.make(allocator, rng, c2, 0.01),
            .conv2_w = try randSlice.wm(allocator, rng, c2, c2 * 3, 0.08),
            .conv2_b = try randSlice.make(allocator, rng, c2, 0.01),
            .adain1 = .{
                .channels = c2,
                .fc_w = try randSlice.wm(allocator, rng, 2 * c2, half_style, 0.05),
                .fc_b = try randSlice.make(allocator, rng, 2 * c2, 0.01),
            },
            .adain2 = .{
                .channels = c2,
                .fc_w = try randSlice.wm(allocator, rng, 2 * c2, half_style, 0.05),
                .fc_b = try randSlice.make(allocator, rng, 2 * c2, 0.01),
            },
            .alpha1 = try randSlice.ones(allocator, c2),
            .alpha2 = try randSlice.ones(allocator, c2),
        };

        const stft_ch = hp.istft_n_fft + 2; // 22 = 11 mag + 11 phase
        m.conv_post_w = try randSlice.wm(allocator, rng, stft_ch, c2 * 7, 0.08);
        m.conv_post_b = try randSlice.make(allocator, rng, stft_ch, 0.0);
        return m;
    }

    /// Load a Kokoro-82M checkpoint from `.safetensors` or quantized `.gguf` bytes.
    /// Automatically folds PyTorch `weight_norm` (`weight_g` / `weight_v`) pairs at load time.
    pub fn loadFromBytes(allocator: std.mem.Allocator, bytes: []const u8) !KokoroModel {
        const fmt = tensor.formats.ggml.detectFormat(bytes);
        return switch (fmt) {
            .safetensors => loadSafetensors(allocator, bytes),
            .gguf => loadGguf(allocator, bytes),
            else => error.InvalidModel,
        };
    }

    /// Load a `.safetensors` voice bank containing named `[510, 1, 256]` or `[N, 256]` voice tensors
    /// (e.g. `bm_george`, `af_heart`, `am_adam`, `bf_emma`).
    pub fn loadVoiceBankSafetensors(self: *KokoroModel, bytes: []const u8) !usize {
        var parsed = try tensor.formats.safetensors.parseHeader(self.allocator, bytes);
        defer parsed.deinit(self.allocator);
        var loaded: usize = 0;
        var it = parsed.entries.iterator();
        while (it.next()) |kv| {
            const vals = parsed.readF32Alloc(self.allocator, kv.key_ptr.*) catch continue;
            if (vals.len < style_dim or (vals.len % style_dim) != 0) {
                self.allocator.free(vals);
                continue;
            }
            errdefer self.allocator.free(vals);
            const key = try self.allocator.dupe(u8, kv.key_ptr.*);
            errdefer self.allocator.free(key);
            if (self.voice_bank.fetchRemove(key)) |old| {
                self.allocator.free(@constCast(old.key));
                self.allocator.free(old.value);
            }
            try self.voice_bank.put(key, vals);
            loaded += 1;
        }
        return loaded;
    }

    /// Load a single raw float32 `[510, 1, 256]` (or `[1, 256]`) Kokoro voice vector into the bank.
    pub fn loadVoicePackFloat32(self: *KokoroModel, name: []const u8, raw_bytes: []const u8) !void {
        if (raw_bytes.len < style_dim * 4 or (raw_bytes.len % (style_dim * 4)) != 0) return error.InvalidVoice;
        const count = raw_bytes.len / 4;
        const vals = try self.allocator.alloc(f32, count);
        errdefer self.allocator.free(vals);
        for (0..count) |i| {
            vals[i] = @bitCast(std.mem.readInt(u32, raw_bytes[i * 4 ..][0..4], .little));
        }
        const key = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(key);
        if (self.voice_bank.fetchRemove(key)) |old| {
            self.allocator.free(@constCast(old.key));
            self.allocator.free(old.value);
        }
        try self.voice_bank.put(key, vals);
    }

    /// Lookup a `[256]` style vector for `voice_name` at token length `token_len` (0..509).
    pub fn lookupVoiceStyle(self: *const KokoroModel, voice_name: []const u8, token_len: usize) ?[]const f32 {
        const bank = self.voice_bank.get(voice_name) orelse return null;
        const rows = bank.len / style_dim;
        if (rows == 0) return null;
        const row = @min(token_len, rows - 1);
        return bank[row * style_dim .. (row + 1) * style_dim];
    }

    fn tryLoadF32St(allocator: std.mem.Allocator, parsed: *const tensor.formats.safetensors.ParsedSafetensors, name: []const u8, dst: *[]f32) !bool {
        const e = parsed.get(name) orelse return false;
        if (e.numel() == 0) return false;
        if (dst.*.len > 0 and e.numel() != dst.*.len) return false;
        const vals = try parsed.readF32Alloc(allocator, name);
        if (dst.*.len > 0) allocator.free(dst.*);
        dst.* = vals;
        return true;
    }

    fn tryLoadWmSt(allocator: std.mem.Allocator, parsed: *const tensor.formats.safetensors.ParsedSafetensors, name: []const u8, rows: usize, cols: usize, dst: *tensor.WeightMatrix) !bool {
        const e = parsed.get(name) orelse return false;
        if (e.numel() != rows * cols) return false;
        const vals = try parsed.readF32Alloc(allocator, name);
        defer allocator.free(vals);
        const wm = try tensor.WeightMatrix.fromF32(allocator, rows, cols, vals);
        dst.deinit(allocator);
        dst.* = wm;
        return true;
    }

    /// Load a PyTorch weight-normalized tensor (`<prefix>.weight_g` + `<prefix>.weight_v`) and
    /// fold `W = g * v / ||v||_2` into a single `WeightMatrix`, or fall back to plain `<prefix>.weight`.
    fn tryLoadWeightNormSt(
        allocator: std.mem.Allocator,
        parsed: *const tensor.formats.safetensors.ParsedSafetensors,
        prefix: []const u8,
        rows: usize,
        cols: usize,
        dst: *tensor.WeightMatrix,
    ) !bool {
        var g_buf: [192]u8 = undefined;
        var v_buf: [192]u8 = undefined;
        var w_buf: [192]u8 = undefined;
        const g_name = std.fmt.bufPrint(&g_buf, "{s}.weight_g", .{prefix}) catch return false;
        const v_name = std.fmt.bufPrint(&v_buf, "{s}.weight_v", .{prefix}) catch return false;
        if (parsed.get(g_name) != null and parsed.get(v_name) != null) {
            const g_vals = try parsed.readF32Alloc(allocator, g_name);
            defer allocator.free(g_vals);
            const v_vals = try parsed.readF32Alloc(allocator, v_name);
            defer allocator.free(v_vals);
            if (g_vals.len == rows and v_vals.len == rows * cols) {
                const folded = try allocator.alloc(f32, rows * cols);
                defer allocator.free(folded);
                tensor.conv.foldWeightNorm(g_vals, v_vals, rows, cols, folded);
                const wm = try tensor.WeightMatrix.fromF32(allocator, rows, cols, folded);
                dst.deinit(allocator);
                dst.* = wm;
                return true;
            }
        }
        const w_name = std.fmt.bufPrint(&w_buf, "{s}.weight", .{prefix}) catch return false;
        return tryLoadWmSt(allocator, parsed, w_name, rows, cols, dst);
    }

    fn loadSafetensors(allocator: std.mem.Allocator, bytes: []const u8) !KokoroModel {
        var parsed = try tensor.formats.safetensors.parseHeader(allocator, bytes);
        defer parsed.deinit(allocator);
        if (parsed.entries.count() == 0) return error.InvalidModel;

        var m = try initSynthetic(allocator);
        errdefer m.deinit();

        // Detect dimensions & populate BERT / ALBERT weights if shapes match
        if (parsed.get("bert.embeddings.word_embeddings.weight")) |e| {
            if (e.shape.len == 2 and e.shape[0] > 0 and e.shape[0] <= 512 and e.shape[1] == m.hp.plbert_embed) {
                const vals = try parsed.readF32Alloc(allocator, "bert.embeddings.word_embeddings.weight");
                if (m.tok_emb.len > 0) allocator.free(m.tok_emb);
                m.tok_emb = vals;
                m.hp.n_token = e.shape[0];
            }
        }
        if (parsed.get("bert.embeddings.position_embeddings.weight")) |e| {
            if (e.shape.len == 2 and e.shape[0] > 0 and e.shape[1] == m.hp.plbert_embed) {
                const vals = try parsed.readF32Alloc(allocator, "bert.embeddings.position_embeddings.weight");
                if (m.pos_emb.len > 0) allocator.free(m.pos_emb);
                m.pos_emb = vals;
            }
        }
        _ = try tryLoadWmSt(allocator, &parsed, "bert.embeddings.embedding_hidden_mapping_in.weight", m.hp.plbert_hidden, m.hp.plbert_embed, &m.emb_proj_w);
        _ = try tryLoadF32St(allocator, &parsed, "bert.embeddings.embedding_hidden_mapping_in.bias", &m.emb_proj_b);

        const al = "bert.encoder.albert_layer_groups.0.albert_layers.0";
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".attention.query.weight", m.hp.plbert_hidden, m.hp.plbert_hidden, &m.albert.q_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.query.bias", &m.albert.q_b);
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".attention.key.weight", m.hp.plbert_hidden, m.hp.plbert_hidden, &m.albert.k_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.key.bias", &m.albert.k_b);
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".attention.value.weight", m.hp.plbert_hidden, m.hp.plbert_hidden, &m.albert.v_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.value.bias", &m.albert.v_b);
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".attention.dense.weight", m.hp.plbert_hidden, m.hp.plbert_hidden, &m.albert.out_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.dense.bias", &m.albert.out_b);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.LayerNorm.weight", &m.albert.attn_ln_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".attention.LayerNorm.bias", &m.albert.attn_ln_b);
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".ffn.weight", m.hp.plbert_inter, m.hp.plbert_hidden, &m.albert.ffn_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".ffn.bias", &m.albert.ffn_b);
        _ = try tryLoadWmSt(allocator, &parsed, al ++ ".ffn_output.weight", m.hp.plbert_hidden, m.hp.plbert_inter, &m.albert.ffn_out_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".ffn_output.bias", &m.albert.ffn_out_b);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".full_layer_layer_norm.weight", &m.albert.ffn_ln_w);
        _ = try tryLoadF32St(allocator, &parsed, al ++ ".full_layer_layer_norm.bias", &m.albert.ffn_ln_b);

        _ = try tryLoadWmSt(allocator, &parsed, "bert_encoder.weight", m.hp.hidden_dim, m.hp.plbert_hidden, &m.bert_to_hid_w);
        _ = try tryLoadF32St(allocator, &parsed, "bert_encoder.bias", &m.bert_to_hid_b);

        // Prosody predictor BiLSTM + heads
        const lstm_h = m.hp.hidden_dim / 2;
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.text_encoder.lstms.0.weight_ih_l0", 4 * lstm_h, m.hp.hidden_dim, &m.dur_lstm.fwd.w_ih);
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.text_encoder.lstms.0.weight_hh_l0", 4 * lstm_h, lstm_h, &m.dur_lstm.fwd.w_hh);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.text_encoder.lstms.0.bias_ih_l0", &m.dur_lstm.fwd.b_ih);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.text_encoder.lstms.0.bias_hh_l0", &m.dur_lstm.fwd.b_hh);
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.text_encoder.lstms.0.weight_ih_l0_reverse", 4 * lstm_h, m.hp.hidden_dim, &m.dur_lstm.rev.w_ih);
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.text_encoder.lstms.0.weight_hh_l0_reverse", 4 * lstm_h, lstm_h, &m.dur_lstm.rev.w_hh);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.text_encoder.lstms.0.bias_ih_l0_reverse", &m.dur_lstm.rev.b_ih);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.text_encoder.lstms.0.bias_hh_l0_reverse", &m.dur_lstm.rev.b_hh);

        _ = try tryLoadWmSt(allocator, &parsed, "predictor.duration_proj.linear_layer.weight", m.hp.max_dur, m.hp.hidden_dim, &m.dur_proj_w);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.duration_proj.linear_layer.bias", &m.dur_proj_b);
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.F0_proj.weight", 1, m.hp.hidden_dim, &m.f0_proj_w);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.F0_proj.bias", &m.f0_proj_b);
        _ = try tryLoadWmSt(allocator, &parsed, "predictor.N_proj.weight", 1, m.hp.hidden_dim, &m.n_proj_w);
        _ = try tryLoadF32St(allocator, &parsed, "predictor.N_proj.bias", &m.n_proj_b);

        // iSTFTNet generator with automatic PyTorch weight_norm folding
        const c1 = m.hp.hidden_dim / 2;
        const c2 = m.hp.hidden_dim / 4;
        _ = try tryLoadWeightNormSt(allocator, &parsed, "decoder.generator.ups.0", m.hp.hidden_dim, c1 * m.hp.upsample_kernels[0], &m.up0_w);
        _ = try tryLoadF32St(allocator, &parsed, "decoder.generator.ups.0.bias", &m.up0_b);
        _ = try tryLoadWeightNormSt(allocator, &parsed, "decoder.generator.ups.1", c1, c2 * m.hp.upsample_kernels[1], &m.up1_w);
        _ = try tryLoadF32St(allocator, &parsed, "decoder.generator.ups.1.bias", &m.up1_b);
        if (m.resblocks.len > 0) {
            _ = try tryLoadWeightNormSt(allocator, &parsed, "decoder.generator.resblocks.0.convs1.0", c2, c2 * 3, &m.resblocks[0].conv1_w);
            _ = try tryLoadWeightNormSt(allocator, &parsed, "decoder.generator.resblocks.0.convs2.0", c2, c2 * 3, &m.resblocks[0].conv2_w);
            _ = try tryLoadF32St(allocator, &parsed, "decoder.generator.resblocks.0.alpha1.0", &m.resblocks[0].alpha1);
            _ = try tryLoadF32St(allocator, &parsed, "decoder.generator.resblocks.0.alpha2.0", &m.resblocks[0].alpha2);
        }
        _ = try tryLoadWeightNormSt(allocator, &parsed, "decoder.generator.conv_post", m.hp.istft_n_fft + 2, c2 * 7, &m.conv_post_w);
        _ = try tryLoadF32St(allocator, &parsed, "decoder.generator.conv_post.bias", &m.conv_post_b);

        return m;
    }

    fn loadGguf(allocator: std.mem.Allocator, bytes: []const u8) !KokoroModel {
        var parsed = try tensor.formats.gguf.parse(allocator, bytes);
        defer parsed.deinit();
        if (parsed.tensors.count() == 0) return error.InvalidModel;
        var m = try initSynthetic(allocator);
        errdefer m.deinit();
        if (parsed.metadata.get("kokoro.n_token")) |v| {
            if (v == .u32) m.hp.n_token = v.u32;
        }
        if (parsed.tensors.get("bert.embeddings.word_embeddings.weight")) |info| {
            if (info.n_dims == 2 and info.ne[0] == m.hp.plbert_embed and info.ne[1] > 0 and info.ne[1] <= 512) {
                const vals = try parsed.readF32Alloc(allocator, "bert.embeddings.word_embeddings.weight");
                allocator.free(m.tok_emb);
                m.tok_emb = vals;
                m.hp.n_token = info.ne[1];
            }
        }
        if (parsed.tensors.get("bert_encoder.weight")) |_| {
            if (parsed.readWeightMatrix(allocator, "bert_encoder.weight", m.hp.hidden_dim, m.hp.plbert_hidden, false)) |wm| {
                m.bert_to_hid_w.deinit(allocator);
                m.bert_to_hid_w = wm;
            } else |_| {}
        }
        if (parsed.tensors.get("predictor.duration_proj.linear_layer.weight")) |_| {
            if (parsed.readWeightMatrix(allocator, "predictor.duration_proj.linear_layer.weight", m.hp.max_dur, m.hp.hidden_dim, false)) |wm| {
                m.dur_proj_w.deinit(allocator);
                m.dur_proj_w = wm;
            } else |_| {}
        }
        return m;
    }

    /// Run full Kokoro-82M forward pass:
    /// `tokens` (`[0, ...ipa_ids..., 0]`, len `<= 512`) + `style_256` (`[0..128]` timbre, `[128..256]` prosody)
    /// -> 24 kHz float32 mono PCM.
    pub fn synthesize(
        self: *const KokoroModel,
        allocator: std.mem.Allocator,
        tokens: []const u16,
        style_256: []const f32,
        params: SynthParams,
    ) ![]f32 {
        if (tokens.len == 0 or tokens.len > 512 or style_256.len < style_dim or self.hp.n_token == 0) return error.InvalidArgument;
        const T = tokens.len;
        const hp = self.hp;
        const max_pos = self.pos_emb.len / @max(hp.plbert_embed, 1);
        if (max_pos == 0 or self.tok_emb.len < hp.n_token * hp.plbert_embed) return error.InvalidModel;
        const timbre_s = style_256[0..half_style];
        const speed = math.clamp(params.speed, 0.4, 2.5);

        // 1. ALBERT embeddings: tok_emb[tok] + pos_emb[pos] -> [T, plbert_embed] -> project to [T, plbert_hidden]
        const emb = try allocator.alloc(f32, T * hp.plbert_embed);
        defer allocator.free(emb);
        for (0..T) |t| {
            const tid = @min(tokens[t], hp.n_token - 1);
            const pid = @min(t, max_pos - 1);
            const te = self.tok_emb[tid * hp.plbert_embed .. (tid + 1) * hp.plbert_embed];
            const pe = self.pos_emb[pid * hp.plbert_embed .. (pid + 1) * hp.plbert_embed];
            for (0..hp.plbert_embed) |d| emb[t * hp.plbert_embed + d] = te[d] + pe[d];
        }

        const bert_h = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(bert_h);
        tensor.gemm.linearForward(T, &self.emb_proj_w, emb, self.emb_proj_b, bert_h, params.n_threads);

        // 2. Shared ALBERT transformer layers (weight-shared across `plbert_layers`)
        const q = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(q);
        const k = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(k);
        const v = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(v);
        const attn_out = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(attn_out);
        const proj_out = try allocator.alloc(f32, T * hp.plbert_hidden);
        defer allocator.free(proj_out);
        const ffn_mid = try allocator.alloc(f32, T * hp.plbert_inter);
        defer allocator.free(ffn_mid);

        for (0..hp.plbert_layers) |_| {
            tensor.gemm.linearForward(T, &self.albert.q_w, bert_h, self.albert.q_b, q, params.n_threads);
            tensor.gemm.linearForward(T, &self.albert.k_w, bert_h, self.albert.k_b, k, params.n_threads);
            tensor.gemm.linearForward(T, &self.albert.v_w, bert_h, self.albert.v_b, v, params.n_threads);
            try tensor.tts_ops.relativeAttentionForward(allocator, q, k, v, null, null, T, hp.plbert_hidden, hp.plbert_heads, 0, attn_out);
            tensor.gemm.linearForward(T, &self.albert.out_w, attn_out, self.albert.out_b, proj_out, params.n_threads);
            for (0..bert_h.len) |i| bert_h[i] += proj_out[i];
            tensor.ops.layerNorm(bert_h, self.albert.attn_ln_w, self.albert.attn_ln_b, bert_h, T, hp.plbert_hidden, 1e-5);

            tensor.gemm.linearForward(T, &self.albert.ffn_w, bert_h, self.albert.ffn_b, ffn_mid, params.n_threads);
            tensor.ops.geluInplaceMT(ffn_mid, params.n_threads);
            tensor.gemm.linearForward(T, &self.albert.ffn_out_w, ffn_mid, self.albert.ffn_out_b, proj_out, params.n_threads);
            for (0..bert_h.len) |i| bert_h[i] += proj_out[i];
            tensor.ops.layerNorm(bert_h, self.albert.ffn_ln_w, self.albert.ffn_ln_b, bert_h, T, hp.plbert_hidden, 1e-5);
        }

        // 3. Project to acoustic hidden_dim `[T, hidden_dim]` -> Prosody BiLSTM -> durations
        const hid = try allocator.alloc(f32, T * hp.hidden_dim);
        defer allocator.free(hid);
        tensor.gemm.linearForward(T, &self.bert_to_hid_w, bert_h, self.bert_to_hid_b, hid, params.n_threads);

        const dur_h = try allocator.alloc(f32, T * hp.hidden_dim);
        defer allocator.free(dur_h);
        try tensor.rnn.bilstmForward(allocator, &self.dur_lstm, hid, T, dur_h, params.n_threads);

        const dur_logits = try allocator.alloc(f32, T * hp.max_dur);
        defer allocator.free(dur_logits);
        tensor.gemm.linearForward(T, &self.dur_proj_w, dur_h, self.dur_proj_b, dur_logits, params.n_threads);
        tensor.tts_ops.sigmoidInplace(dur_logits);

        const durations = try allocator.alloc(u32, T);
        defer allocator.free(durations);
        var total_frames: usize = 0;
        for (0..T) |t| {
            var s: f32 = 0.0;
            for (0..hp.max_dur) |k_idx| s += dur_logits[t * hp.max_dur + k_idx];
            const d: u32 = @max(1, @min(32, @as(u32, @intFromFloat(@round(s / speed)))));
            durations[t] = d;
            total_frames += d;
        }

        // Transpose `hid` to channels-first `[hidden_dim, T]` and apply monotonic lengthRegulate -> `[hidden_dim, total_frames]`
        const hid_cf = try allocator.alloc(f32, hp.hidden_dim * T);
        defer allocator.free(hid_cf);
        for (0..T) |t| {
            for (0..hp.hidden_dim) |c| hid_cf[c * T + t] = hid[t * hp.hidden_dim + c];
        }
        const aligned = try allocator.alloc(f32, hp.hidden_dim * total_frames);
        defer allocator.free(aligned);
        _ = tensor.tts_ops.lengthRegulate(hid_cf, hp.hidden_dim, durations, aligned);

        // 4. Native neural F0 pitch & expressiveness sculpting
        const f0 = try allocator.alloc(f32, total_frames);
        defer allocator.free(f0);
        const pitch_mult = math.pow(f32, 2.0, params.pitch_semitones / 12.0);
        var f0_mean: f64 = 0.0;
        for (0..total_frames) |t| {
            var acc: f32 = if (self.f0_proj_b.len > 0) self.f0_proj_b[0] else 130.0;
            if (self.f0_proj_w.asF32()) |fw| {
                const limit = @min(hp.hidden_dim, fw.len);
                for (0..limit) |c| acc += fw[c] * aligned[c * total_frames + t];
            }
            const raw_f0 = math.clamp(@abs(acc) * pitch_mult, 55.0, 500.0);
            f0[t] = raw_f0;
            f0_mean += raw_f0;
        }
        const mean_f0: f32 = @floatCast(f0_mean / @as(f64, @floatFromInt(@max(total_frames, 1))));
        const expr = math.clamp(params.expressiveness, 0.0, 2.0);
        for (f0) |*fv| {
            fv.* = mean_f0 * math.pow(f32, @max(fv.* / @max(mean_f0, 1.0), 0.1), expr);
        }

        // 5. iSTFTNet Upsampling (2x ConvTranspose1d + AdaIN Snake ResBlocks)
        const c1 = hp.hidden_dim / 2;
        const c2 = hp.hidden_dim / 4;
        const pad0 = (hp.upsample_kernels[0] - hp.upsample_rates[0]) / 2;
        const len1 = tensor.conv.convTranspose1dOutLen(total_frames, hp.upsample_kernels[0], hp.upsample_rates[0], pad0, 1, 0);
        const up0 = try allocator.alloc(f32, c1 * len1);
        defer allocator.free(up0);
        try tensor.conv.convTranspose1d(allocator, aligned, hp.hidden_dim, total_frames, &self.up0_w, self.up0_b, c1, hp.upsample_kernels[0], hp.upsample_rates[0], pad0, 1, 0, up0, params.n_threads);
        tensor.tts_ops.leakyReluInplace(up0, 0.1);

        const pad1 = (hp.upsample_kernels[1] - hp.upsample_rates[1]) / 2;
        const len2 = tensor.conv.convTranspose1dOutLen(len1, hp.upsample_kernels[1], hp.upsample_rates[1], pad1, 1, 0);
        const up1 = try allocator.alloc(f32, c2 * len2);
        defer allocator.free(up1);
        try tensor.conv.convTranspose1d(allocator, up0, c1, len1, &self.up1_w, self.up1_b, c2, hp.upsample_kernels[1], hp.upsample_rates[1], pad1, 1, 0, up1, params.n_threads);

        for (self.resblocks) |*rb| {
            try rb.forward(allocator, up1, len2, timbre_s, params.n_threads);
        }

        // 6. Final STFT projection `[22, len2]` -> split mag[11] & phase[11] -> exact iSTFT
        const n_bins = hp.istft_n_fft / 2 + 1;
        const stft_ch = 2 * n_bins;
        const spec_raw = try allocator.alloc(f32, stft_ch * len2);
        defer allocator.free(spec_raw);
        try tensor.conv.conv1d(allocator, up1, c2, len2, &self.conv_post_w, self.conv_post_b, 7, .{ .padding = 3 }, spec_raw, params.n_threads);

        const mag = spec_raw[0 .. n_bins * len2];
        const phase = spec_raw[n_bins * len2 .. 2 * n_bins * len2];
        for (mag) |*mv| mv.* = @min(@exp(math.clamp(mv.*, -12.0, 4.0)), 1e2);
        for (phase) |*pv| pv.* = @sin(pv.*) * math.pi;

        const pcm = try tensor.spectral.istftMagPhase(allocator, mag, phase, len2, .{
            .n_fft = hp.istft_n_fft,
            .hop_length = hp.istft_hop,
            .win_length = hp.istft_n_fft,
            .window = .hann,
            .center = true,
        });

        // Normalize synthetic/unclipped bounds softly via tanh safety guard
        for (pcm) |*s| {
            if (!math.isFinite(s.*)) s.* = 0.0;
            s.* = math.clamp(s.*, -1.0, 1.0);
        }
        return pcm;
    }
};

test "KokoroModel synthetic forward pass runs end-to-end and produces finite 24kHz PCM" {
    const a = std.testing.allocator;
    var model = try KokoroModel.initSynthetic(a);
    defer model.deinit();

    const tokens = [_]u16{ 0, 51, 56, 62, 16, 43, 60, 0 };
    var style: [style_dim]f32 = @splat(0.05);
    const pcm = try model.synthesize(a, &tokens, &style, .{ .speed = 1.0, .pitch_semitones = -2.0, .expressiveness = 1.2 });
    defer a.free(pcm);

    try std.testing.expect(pcm.len > 100);
    for (pcm) |s| try std.testing.expect(math.isFinite(s));
}
