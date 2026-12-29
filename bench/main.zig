const std = @import("std");
const bench = @import("bench");
const tts = @import("tts");

var g_engine: ?tts.TtsEngine = null;
var g_voice: ?tts.Voice = null;
var sink: usize = 0;

fn benchG2pPhonemize() void {
    var g2p = tts.g2p.frontend.phonemize(std.heap.smp_allocator, "1st legion, don't falter! We have $125 at 14:30 for King Henry IV.", .{ .locale = .en }) catch unreachable;
    sink +%= g2p.full_ipa.len;
    g2p.deinit(std.heap.smp_allocator);
}

fn benchG2pMultilingualDeFr() void {
    var de = tts.g2p.frontend.phonemize(std.heap.smp_allocator, "Über 1000 Siedler marschieren 25km zur Goldmine!", .{ .locale = .de }) catch unreachable;
    sink +%= de.full_ipa.len;
    de.deinit(std.heap.smp_allocator);
    var fr = tts.g2p.frontend.phonemize(std.heap.smp_allocator, "Les Égyptiens avancent pendant la nuit avec €12,50.", .{ .locale = .fr }) catch unreachable;
    sink +%= fr.full_ipa.len;
    fr.deinit(std.heap.smp_allocator);
}

fn benchG2pAcronymsSemver() void {
    var g2p = tts.g2p.frontend.phonemize(
        std.heap.smp_allocator,
        "<p>zig-tts v0.1.0 API SDK runs 10-20x faster with <prosody volume=\"+3dB\">SSML</prosody>.</p>",
        .{ .locale = .en },
    ) catch unreachable;
    sink +%= g2p.full_ipa.len;
    g2p.deinit(std.heap.smp_allocator);
}

fn benchKokoroVocabTokenize() void {
    const toks = tts.g2p.vocab.encodeKokoroTokens(
        std.heap.smp_allocator,
        "fˈɪl ðə tɹˈɛʒɚɹi wɪð ˈɑnəst ɡˈoʊld, kˈæptən, ænd dʒˈupɪtɚ ʃˈæl tˈoʊst jɔɹ nˈeɪm.",
    ) catch unreachable;
    sink +%= toks.len;
    std.heap.smp_allocator.free(toks);
}

fn benchAnalyzePcm() void {
    const buf = g_pcm_bench[0..];
    const st = tts.fx.master.analyzePcm(buf, 24000);
    sink +%= st.clipped_samples;
}

var g_pcm_bench: [24000]f32 = undefined;

fn benchZvoiceRoundTrip() void {
    const v = &g_voice.?;
    const packed_bytes = tts.voice.pack.writeZvoice(std.heap.smp_allocator, v) catch unreachable;
    defer std.heap.smp_allocator.free(packed_bytes);
    var reloaded = tts.voice.pack.loadFromBytes(std.heap.smp_allocator, packed_bytes) catch unreachable;
    sink +%= reloaded.style_vector.len;
    reloaded.deinit(std.heap.smp_allocator);
}

fn benchFormantJupiter() void {
    const eng = &g_engine.?;
    const v = &g_voice.?;
    var res = eng.synthesize(v, "Fill the treasury with honest gold, Captain!", .{ .engine = .formant }) catch unreachable;
    sink +%= res.samples.len;
    res.deinit(std.heap.smp_allocator);
}

fn benchFormant48kSinc() void {
    const eng = &g_engine.?;
    const v = &g_voice.?;
    var res = eng.synthesize(v, "Build the harbor before sunset!", .{ .engine = .formant, .sample_rate = 48000 }) catch unreachable;
    sink +%= res.samples.len;
    res.deinit(std.heap.smp_allocator);
}

fn benchStereoDialogue() void {
    const eng = &g_engine.?;
    const raw =
        \\{"sample_rate":24000,"stereo":true,"turns":[
        \\  {"voice":"settlers.jupiter","speaker":"Jupiter","text":"Rome stands!","pan":-0.45,"pause_after_ms":120},
        \\  {"voice":"settlers.horus","speaker":"Horus","text":"So does the sun!","pan":0.45,"pause_after_ms":0}
        \\]}
    ;
    var script = tts.batch.Dialogue.parseScriptJson(std.heap.smp_allocator, raw) catch unreachable;
    defer script.deinit(std.heap.smp_allocator);
    var res = tts.batch.Dialogue.renderDialogue(std.heap.smp_allocator, eng, &script, .formant) catch unreachable;
    sink +%= res.samples.len;
    res.deinit(std.heap.smp_allocator);
}

pub fn main(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    const out_path = if (args.len > 1) args[1] else "zig-out/bench.json";
    if (std.fs.path.dirname(out_path)) |dir| try std.Io.Dir.cwd().createDirPath(init.io, dir);

    g_engine = try tts.TtsEngine.init(std.heap.smp_allocator, .{});
    defer g_engine.?.deinit();
    g_voice = try g_engine.?.loadPresetVoice("settlers.jupiter");
    defer g_voice.?.deinit(std.heap.smp_allocator);

    for (0..g_pcm_bench.len) |i| {
        g_pcm_bench[i] = 0.35 * @sin(2.0 * std.math.pi * 220.0 * @as(f32, @floatFromInt(i)) / 24000.0);
    }

    var suite = bench.BenchmarkSuite.init(init.gpa, init.io);
    defer suite.deinit();
    try suite.add("g2p phonemize en (normalizer + contractions)", benchG2pPhonemize);
    try suite.add("g2p phonemize de+fr (utf8 casefold + compounds)", benchG2pMultilingualDeFr);
    try suite.add("g2p acronyms + ranges + semver + ssml", benchG2pAcronymsSemver);
    try suite.add("kokoro vocab O(1) lut tokenize", benchKokoroVocabTokenize);
    try suite.add("analyzePcm 1s 24kHz telemetry", benchAnalyzePcm);
    try suite.add("zvoice pack + sha256 verify round-trip", benchZvoiceRoundTrip);
    try suite.add("formant synthesize settlers.jupiter (24kHz)", benchFormantJupiter);
    try suite.add("formant + 48kHz kaiser-sinc resample", benchFormant48kSinc);
    try suite.add("stereo 2-speaker dialogue mix", benchStereoDialogue);
    suite.setBaseline(out_path);
    try suite.run();
    std.mem.doNotOptimizeAway(sink);
}
