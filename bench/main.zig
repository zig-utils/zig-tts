const std = @import("std");
const bench = @import("bench");
const tts = @import("tts");

var g_engine: ?tts.TtsEngine = null;
var g_voice: ?tts.Voice = null;
var sink: usize = 0;

fn benchFormantJupiter() void {
    const eng = &g_engine.?;
    const v = &g_voice.?;
    var res = eng.synthesize(v, "Fill the treasury with honest gold, Captain!", .{ .engine = .formant }) catch unreachable;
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

    var suite = bench.BenchmarkSuite.init(init.gpa, init.io);
    defer suite.deinit();
    try suite.add("formant synthesize settlers.jupiter", benchFormantJupiter);
    suite.setBaseline(out_path);
    try suite.run();
    std.mem.doNotOptimizeAway(sink);
}
