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
    var buf: [1024]u8 = undefined;

    for (0..iterations) |iter| {
        const len = random.uintLessThan(usize, buf.len + 1);
        random.bytes(buf[0..len]);

        // Fuzz markup parser
        if (tts.g2p.markup.parseMarkup(init.gpa, buf[0..len], false)) |spans| {
            init.gpa.free(spans);
        } else |_| {}

        // Fuzz G2P frontend (only small printable-biased slices every 8th iter to keep fuzz fast)
        if ((iter & 7) == 0 and len <= 128) {
            if (tts.g2p.frontend.phonemize(init.gpa, buf[0..len], .{ .locale = .en })) |res_val| {
                var r = res_val;
                r.deinit(init.gpa);
            } else |_| {}
        }

        // Fuzz .zvoice / .voice.json loader
        if (len >= 64 and (iter & 3) == 1) @memcpy(buf[0..4], "ZVCE");
        if (tts.voice.pack.loadFromBytes(init.gpa, buf[0..len])) |v_val| {
            var v = v_val;
            v.deinit(init.gpa);
        } else |_| {}

        // Fuzz .zlex validator & lookup
        if (len >= 48 and (iter & 3) == 2) @memcpy(buf[0..4], "ZLEX");
        _ = tts.g2p.lexicon.ZlexReader.lookup(buf[0..len], "test");

        // Fuzz batch manifest parser
        if (tts.batch.Pipeline.parseManifest(init.gpa, buf[0..len])) |m_val| {
            var m = m_val;
            m.deinit(init.gpa);
        } else |_| {}
    }

    std.debug.print("zig-tts fuzz: {d} cases, seed {d}, ok\n", .{ iterations, seed });
}
