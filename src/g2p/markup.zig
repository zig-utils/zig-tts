//! Inline SSML-lite & Misaki Markdown markup parser:
//! - `<pause 350ms>` / `<break time="350ms"/>`
//! - `<rate 0.85>...</rate>`
//! - `<pitch -2st>...</pitch>`
//! - `<emphasis>...</emphasis>`
//! - `<ipa>...</ipa>` and `[word](/ipa/)`
//! Bounded nesting depth (<= 8), linear O(N) scan with zero backtracking.
const std = @import("std");

pub const SpanKind = enum {
    text,
    ipa,
    pause,
};

pub const Span = struct {
    kind: SpanKind,
    content: []const u8, // borrowed slice into source text
    pause_ms: u32 = 0,
    rate_scale: f32 = 1.0,
    pitch_semitones: f32 = 0.0,
    emphasis: f32 = 1.0,
};

const ProsodyState = struct {
    rate: f32 = 1.0,
    pitch: f32 = 0.0,
    emphasis: f32 = 1.0,
};

pub fn parseMarkup(allocator: std.mem.Allocator, input: []const u8, strict: bool) ![]Span {
    var spans: std.ArrayList(Span) = .empty;
    errdefer spans.deinit(allocator);

    var stack: [8]ProsodyState = undefined;
    var depth: usize = 0;
    var cur = ProsodyState{};

    var text_start: usize = 0;
    var i: usize = 0;

    while (i < input.len) {
        // Misaki Markdown IPA override: `[word](/ipa/)`
        if (input[i] == '[') {
            if (std.mem.indexOfPos(u8, input, i + 1, "](/")) |mid| {
                if (std.mem.indexOfPos(u8, input, mid + 3, "/)")) |end| {
                    if (i > text_start) {
                        try spans.append(allocator, .{
                            .kind = .text,
                            .content = input[text_start..i],
                            .rate_scale = cur.rate,
                            .pitch_semitones = cur.pitch,
                            .emphasis = cur.emphasis,
                        });
                    }
                    try spans.append(allocator, .{
                        .kind = .ipa,
                        .content = input[mid + 3 .. end],
                        .rate_scale = cur.rate,
                        .pitch_semitones = cur.pitch,
                        .emphasis = cur.emphasis,
                    });
                    i = end + 2;
                    text_start = i;
                    continue;
                }
            }
        }

        if (input[i] == '<') {
            const close = std.mem.indexOfScalarPos(u8, input, i + 1, '>') orelse {
                if (strict) return error.InvalidMarkup;
                i += 1;
                continue;
            };
            const tag = std.mem.trim(u8, input[i + 1 .. close], " \t");
            if (tag.len == 0) {
                if (strict) return error.InvalidMarkup;
                i = close + 1;
                continue;
            }

            if (i > text_start) {
                try spans.append(allocator, .{
                    .kind = .text,
                    .content = input[text_start..i],
                    .rate_scale = cur.rate,
                    .pitch_semitones = cur.pitch,
                    .emphasis = cur.emphasis,
                });
            }

            if (tag[0] == '/') {
                if (depth == 0) {
                    if (strict) return error.InvalidMarkup;
                } else {
                    depth -= 1;
                    cur = stack[depth];
                }
            } else if (std.mem.startsWith(u8, tag, "pause") or std.mem.startsWith(u8, tag, "break")) {
                const ms = parseDurationMs(tag) orelse 250;
                try spans.append(allocator, .{ .kind = .pause, .content = "", .pause_ms = @min(ms, 5000) });
            } else if (std.mem.startsWith(u8, tag, "ipa")) {
                const end_ipa = std.mem.indexOfPos(u8, input, close + 1, "</ipa>") orelse {
                    if (strict) return error.InvalidMarkup;
                    i = close + 1;
                    text_start = i;
                    continue;
                };
                try spans.append(allocator, .{
                    .kind = .ipa,
                    .content = input[close + 1 .. end_ipa],
                    .rate_scale = cur.rate,
                    .pitch_semitones = cur.pitch,
                    .emphasis = cur.emphasis,
                });
                i = end_ipa + 6;
                text_start = i;
                continue;
            } else if (std.mem.startsWith(u8, tag, "rate")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (parseFirstFloat(tag[4..])) |v| {
                    cur.rate = std.math.clamp(cur.rate * v, 0.4, 2.5);
                }
            } else if (std.mem.startsWith(u8, tag, "pitch")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (parseFirstFloat(tag[5..])) |v| {
                    cur.pitch = std.math.clamp(cur.pitch + v, -12.0, 12.0);
                }
            } else if (std.mem.startsWith(u8, tag, "emphasis")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                cur.emphasis = 1.35;
            } else if (strict) {
                return error.InvalidMarkup;
            }

            i = close + 1;
            text_start = i;
            continue;
        }
        i += 1;
    }

    if (text_start < input.len) {
        try spans.append(allocator, .{
            .kind = .text,
            .content = input[text_start..],
            .rate_scale = cur.rate,
            .pitch_semitones = cur.pitch,
            .emphasis = cur.emphasis,
        });
    }
    return spans.toOwnedSlice(allocator);
}

fn parseDurationMs(tag: []const u8) ?u32 {
    const val = parseFirstFloat(tag) orelse return null;
    if (val <= 0) return null;
    if (std.mem.indexOf(u8, tag, "ms") != null) return @intFromFloat(@min(val, 5000.0));
    if (std.mem.indexOfScalar(u8, tag, 's') != null) return @intFromFloat(@min(val * 1000.0, 5000.0));
    return @intFromFloat(@min(val, 5000.0));
}

fn parseFirstFloat(s: []const u8) ?f32 {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (std.ascii.isDigit(s[i]) or ((s[i] == '-' or s[i] == '+') and i + 1 < s.len and std.ascii.isDigit(s[i + 1]))) {
            var j = i + 1;
            while (j < s.len and (std.ascii.isDigit(s[j]) or s[j] == '.')) j += 1;
            return std.fmt.parseFloat(f32, s[i..j]) catch null;
        }
    }
    return null;
}

test "parseMarkup handles pause, rate, pitch, and Misaki IPA" {
    const a = std.testing.allocator;
    const spans = try parseMarkup(a, "Hail [Q'nqüra](/kənˈkjʊəɹə/)!<pause 300ms><pitch -2st>Rise!</pitch>", true);
    defer a.free(spans);
    try std.testing.expectEqual(@as(usize, 5), spans.len);
    try std.testing.expectEqual(SpanKind.ipa, spans[1].kind);
    try std.testing.expectEqualStrings("kənˈkjʊəɹə", spans[1].content);
    try std.testing.expectEqual(@as(u32, 300), spans[3].pause_ms);
    try std.testing.expectApproxEqAbs(@as(f32, -2.0), spans[4].pitch_semitones, 1e-5);
}
