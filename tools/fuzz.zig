//! Deterministic fuzzing for `zig-tts`: G2P normalizer, SSML-lite markup, `.zlex`,
//! `.voice.json` / `.zvoice` containers, and batch manifest parser.
const std = @import("std");
const tts = @import("tts");

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const iterations = if (args.len > 1) try std.fmt.parseInt(usize, args[1], 10) else 10_000;
    const seed = if (args.len > 2) try std.fmt.parseInt(u64, args[2], 10) else 0x5eed_5eed;

    var prng = std.Random.DefaultPrng.init(seed);
    const random = prng.random();
    var buf: [1024]u8 align(4) = undefined;

    for (0..iterations) |iter| {
        const len = random.uintLessThan(usize, buf.len + 1);
        random.bytes(buf[0..len]);

        // Fuzz markup parser (lenient + strict SSML) and caption markup stripper
        if (tts.g2p.markup.parseMarkup(init.gpa, buf[0..len], (iter & 1) == 1)) |spans| {
            init.gpa.free(spans);
        } else |_| {}
        if (tts.g2p.markup.stripMarkup(init.gpa, buf[0..len])) |clean| {
            init.gpa.free(clean);
        } else |_| {}

        // Fuzz clause splitter directly on arbitrary bytes
        if ((iter & 3) == 0 and len <= 256) {
            if (tts.g2p.normalize.splitClauses(init.gpa, buf[0..len], 64)) |clauses| {
                for (clauses) |c| init.gpa.free(c.text);
                init.gpa.free(clauses);
            } else |_| {}
        }

        // Fuzz multilingual G2P frontends (EN / DE / FR)
        if ((iter & 7) == 0 and len <= 128) {
            const loc: tts.Locale = switch ((iter >> 3) % 3) {
                0 => .en,
                1 => .de,
                else => .fr,
            };
            if (tts.g2p.frontend.phonemize(init.gpa, buf[0..len], .{ .locale = loc })) |res_val| {
                var r = res_val;
                r.deinit(init.gpa);
            } else |_| {}
        }

        // Fuzz .zvoice / .voice.json loader and round-trip JSON serializer
        if (len >= 64 and (iter & 3) == 1) @memcpy(buf[0..4], "ZVCE");
        if (tts.voice.pack.loadFromBytes(init.gpa, buf[0..len])) |v_val| {
            var v = v_val;
            defer v.deinit(init.gpa);
            if (tts.voice.pack.writeVoiceJson(init.gpa, &v)) |rejson| {
                init.gpa.free(rejson);
            } else |_| {}
        } else |_| {}

        // Fuzz .zlex validator, metadata & lookup
        if (len >= 48 and (iter & 3) == 2) @memcpy(buf[0..4], "ZLEX");
        _ = tts.g2p.lexicon.ZlexReader.entryCount(buf[0..len]);
        _ = tts.g2p.lexicon.ZlexReader.locale(buf[0..len]);
        _ = tts.g2p.lexicon.ZlexReader.lookup(buf[0..len], "test");

        // Fuzz batch manifest parser
        if (tts.batch.Pipeline.parseManifest(init.gpa, buf[0..len])) |m_val| {
            var m = m_val;
            m.deinit(init.gpa);
        } else |_| {}

        // Fuzz stereo dialogue JSON parser
        if (tts.batch.Dialogue.parseScriptJson(init.gpa, buf[0..len])) |s_val| {
            var s = s_val;
            s.deinit(init.gpa);
        } else |_| {}

        // Fuzz Piper VITS .onnx.json config parser
        if (tts.engine.vits.parsePiperConfigJson(init.gpa, buf[0..len])) |cfg_val| {
            var cfg = cfg_val;
            cfg.deinit();
        } else |_| {}

        // Fuzz Kokoro IPA vocab tokenizer (ASCII LUT + affricate folding + UTF-8 decoding)
        if ((iter & 3) == 3 and len <= 128) {
            if (tts.g2p.vocab.encodeKokoroTokens(init.gpa, buf[0..len])) |toks| {
                init.gpa.free(toks);
            } else |_| {}
        }

        // Fuzz locale parser, alias resolver, preset lookup, and PCM telemetry analyzer
        _ = tts.Locale.parse(buf[0..@min(len, 64)]);
        _ = tts.voice.presets.resolveAlias(buf[0..@min(len, 64)]);
        if (tts.voice.presets.loadBuiltin(init.gpa, buf[0..@min(len, 64)])) |opt_v| {
            if (opt_v) |v_val| {
                var v = v_val;
                v.deinit(init.gpa);
            }
        } else |_| {}
        if (len >= 4) {
            const aligned_len = (len / 4) * 4;
            const floats: []const f32 = std.mem.bytesAsSlice(f32, @as([]align(@alignOf(f32)) const u8, @alignCast(buf[0..aligned_len])));
            const stats = tts.fx.master.analyzePcm(floats, if ((iter & 15) == 0) 0 else 24000);
            const lip = tts.batch.Pipeline.computeLipSyncEnvelope(floats);
            std.mem.doNotOptimizeAway(stats);
            std.mem.doNotOptimizeAway(lip);
        }
        // Fuzz audio container decoder on arbitrary bytes
        if (tts.fx.master.decodeAudioBytes(init.gpa, buf[0..len])) |dec_val| {
            var dec = dec_val;
            dec.deinit(init.gpa);
        } else |_| {}
    }

    std.debug.print("zig-tts fuzz: {d} cases, seed {d}, ok\n", .{ iterations, seed });
}
