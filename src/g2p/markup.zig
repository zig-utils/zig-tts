//! Inline SSML-lite, W3C SSML subset & Misaki Markdown markup parser:
//! - `<speak>...</speak>` (transparent W3C SSML wrapper)
//! - `<pause 350ms>` / `<break time="350ms"/>`
//! - `<rate 0.85>...</rate>`, `<pitch -2st>...</pitch>`, `<prosody rate="85%" pitch="-2st">...</prosody>`
//! - `<emphasis>...</emphasis>`
//! - `<sub alias="replacement">original</sub>`
//! - `<say-as interpret-as="characters|spell-out|digits">NASA</say-as>`
//! - `<ipa>...</ipa>` and `[word](/ipa/)`
//! Bounded nesting depth (<= 8), linear O(N) scan with zero backtracking.
const std = @import("std");

pub const SpanKind = enum {
    text,
    ipa,
    pause,
    spell_out,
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

            if (std.mem.startsWith(u8, tag, "speak") or std.mem.eql(u8, tag, "/speak")) {
                // Transparent W3C SSML root wrapper
            } else if (tag[0] == '/') {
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
            } else if (std.mem.startsWith(u8, tag, "sub")) {
                const end_sub = std.mem.indexOfPos(u8, input, close + 1, "</sub>") orelse {
                    if (strict) return error.InvalidMarkup;
                    i = close + 1;
                    text_start = i;
                    continue;
                };
                const replacement = extractAttr(tag, "alias") orelse input[close + 1 .. end_sub];
                try spans.append(allocator, .{
                    .kind = .text,
                    .content = replacement,
                    .rate_scale = cur.rate,
                    .pitch_semitones = cur.pitch,
                    .emphasis = cur.emphasis,
                });
                i = end_sub + 6;
                text_start = i;
                continue;
            } else if (std.mem.startsWith(u8, tag, "say-as")) {
                const end_sa = std.mem.indexOfPos(u8, input, close + 1, "</say-as>") orelse {
                    if (strict) return error.InvalidMarkup;
                    i = close + 1;
                    text_start = i;
                    continue;
                };
                const mode = extractAttr(tag, "interpret-as") orelse "characters";
                const is_spell = std.mem.eql(u8, mode, "characters") or std.mem.eql(u8, mode, "spell-out") or std.mem.eql(u8, mode, "digits");
                try spans.append(allocator, .{
                    .kind = if (is_spell) .spell_out else .text,
                    .content = input[close + 1 .. end_sa],
                    .rate_scale = cur.rate,
                    .pitch_semitones = cur.pitch,
                    .emphasis = cur.emphasis,
                });
                i = end_sa + 9;
                text_start = i;
                continue;
            } else if (std.mem.startsWith(u8, tag, "prosody")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (extractAttr(tag, "rate")) |rv| {
                    if (parseRateAttr(rv)) |r| cur.rate = std.math.clamp(cur.rate * r, 0.4, 2.5);
                }
                if (extractAttr(tag, "pitch")) |pv| {
                    if (parsePitchAttr(pv)) |p| cur.pitch = std.math.clamp(cur.pitch + p, -12.0, 12.0);
                }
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

fn extractAttr(tag: []const u8, attr_name: []const u8) ?[]const u8 {
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, tag, pos, attr_name)) |idx| {
        const after_name = idx + attr_name.len;
        if (after_name < tag.len and tag[after_name] == '=') {
            const q_idx = after_name + 1;
            if (q_idx < tag.len and (tag[q_idx] == '"' or tag[q_idx] == '\'')) {
                const quote = tag[q_idx];
                if (std.mem.indexOfScalarPos(u8, tag, q_idx + 1, quote)) |end_q| {
                    return tag[q_idx + 1 .. end_q];
                }
            }
        }
        pos = after_name;
    }
    return null;
}

fn parseRateAttr(s: []const u8) ?f32 {
    if (std.ascii.eqlIgnoreCase(s, "x-slow")) return 0.72;
    if (std.ascii.eqlIgnoreCase(s, "slow")) return 0.85;
    if (std.ascii.eqlIgnoreCase(s, "medium")) return 1.0;
    if (std.ascii.eqlIgnoreCase(s, "fast")) return 1.18;
    if (std.ascii.eqlIgnoreCase(s, "x-fast")) return 1.35;
    const v = parseFirstFloat(s) orelse return null;
    if (std.mem.indexOfScalar(u8, s, '%') != null) return v / 100.0;
    return v;
}

fn parsePitchAttr(s: []const u8) ?f32 {
    if (std.ascii.eqlIgnoreCase(s, "x-low")) return -4.0;
    if (std.ascii.eqlIgnoreCase(s, "low")) return -2.0;
    if (std.ascii.eqlIgnoreCase(s, "medium")) return 0.0;
    if (std.ascii.eqlIgnoreCase(s, "high")) return 2.0;
    if (std.ascii.eqlIgnoreCase(s, "x-high")) return 4.0;
    return parseFirstFloat(s);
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

test "parseMarkup handles W3C SSML speak, prosody, sub, say-as, pause, and Misaki IPA" {
    const a = std.testing.allocator;
    const spans = try parseMarkup(a, "<speak>Hail [Q'nqüra](/kənˈkjʊəɹə/)!<break time=\"300ms\"/><prosody rate=\"85%\" pitch=\"-2st\"><sub alias=\"Settlers Three\">S3</sub> <say-as interpret-as=\"characters\">XP</say-as></prosody></speak>", true);
    defer a.free(spans);
    try std.testing.expectEqual(SpanKind.ipa, spans[1].kind);
    try std.testing.expectEqual(@as(u32, 300), spans[3].pause_ms);
    try std.testing.expectEqualStrings("Settlers Three", spans[4].content);
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), spans[4].rate_scale, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, -2.0), spans[4].pitch_semitones, 1e-4);
    try std.testing.expectEqual(SpanKind.spell_out, spans[6].kind);
    try std.testing.expectEqualStrings("XP", spans[6].content);
}
