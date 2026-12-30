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
    volume_scale: f32 = 1.0,
};

const ProsodyState = struct {
    rate: f32 = 1.0,
    pitch: f32 = 0.0,
    emphasis: f32 = 1.0,
    volume: f32 = 1.0,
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
                            .volume_scale = cur.volume,
                        });
                    }
                    try spans.append(allocator, .{
                        .kind = .ipa,
                        .content = input[mid + 3 .. end],
                        .rate_scale = cur.rate,
                        .pitch_semitones = cur.pitch,
                        .emphasis = cur.emphasis,
                        .volume_scale = cur.volume,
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
                    .volume_scale = cur.volume,
                });
            }

            if (tagMatches(tag, "speak") or tagMatches(tag, "/speak") or
                tagMatches(tag, "p") or tagMatches(tag, "s"))
            {
                // Transparent W3C SSML structural wrapper (`<speak>`, `<p>`, `<s>`)
            } else if (tagMatches(tag, "/p")) {
                try spans.append(allocator, .{ .kind = .pause, .content = "", .pause_ms = 450 });
            } else if (tagMatches(tag, "/s")) {
                try spans.append(allocator, .{ .kind = .pause, .content = "", .pause_ms = 240 });
            } else if (tag[0] == '/') {
                if (depth == 0) {
                    if (strict) return error.InvalidMarkup;
                } else {
                    depth -= 1;
                    cur = stack[depth];
                }
            } else if (tagMatches(tag, "pause") or tagMatches(tag, "break")) {
                const ms = parseBreakDurationMs(tag) orelse 250;
                if (ms > 0) {
                    try spans.append(allocator, .{ .kind = .pause, .content = "", .pause_ms = @min(ms, 5000) });
                }
            } else if (tagMatches(tag, "ipa")) {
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
                    .volume_scale = cur.volume,
                });
                i = end_ipa + 6;
                text_start = i;
                continue;
            } else if (tagMatches(tag, "sub")) {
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
                    .volume_scale = cur.volume,
                });
                i = end_sub + 6;
                text_start = i;
                continue;
            } else if (tagMatches(tag, "say-as")) {
                const end_sa = std.mem.indexOfPos(u8, input, close + 1, "</say-as>") orelse {
                    if (strict) return error.InvalidMarkup;
                    i = close + 1;
                    text_start = i;
                    continue;
                };
                const mode = extractAttr(tag, "interpret-as") orelse "characters";
                const is_spell = std.mem.eql(u8, mode, "characters") or std.mem.eql(u8, mode, "spell-out") or std.mem.eql(u8, mode, "digits") or std.mem.eql(u8, mode, "telephone");
                try spans.append(allocator, .{
                    .kind = if (is_spell) .spell_out else .text,
                    .content = input[close + 1 .. end_sa],
                    .rate_scale = cur.rate,
                    .pitch_semitones = cur.pitch,
                    .emphasis = cur.emphasis,
                    .volume_scale = cur.volume,
                });
                i = end_sa + 9;
                text_start = i;
                continue;
            } else if (tagMatches(tag, "prosody")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (extractAttr(tag, "rate")) |rv| {
                    if (parseRateAttr(rv)) |r| cur.rate = std.math.clamp(cur.rate * r, 0.4, 2.5);
                }
                if (extractAttr(tag, "pitch")) |pv| {
                    if (parsePitchAttr(pv)) |p| cur.pitch = std.math.clamp(cur.pitch + p, -12.0, 12.0);
                }
                if (extractAttr(tag, "volume")) |vv| {
                    if (parseVolumeAttr(vv)) |v| cur.volume = std.math.clamp(cur.volume * v, 0.0, 2.0);
                }
            } else if (tagMatches(tag, "rate")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (parseFirstFloat(tag[4..])) |v| {
                    cur.rate = std.math.clamp(cur.rate * v, 0.4, 2.5);
                }
            } else if (tagMatches(tag, "pitch")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                if (parseFirstFloat(tag[5..])) |v| {
                    cur.pitch = std.math.clamp(cur.pitch + v, -12.0, 12.0);
                }
            } else if (tagMatches(tag, "emphasis")) {
                if (depth >= stack.len) return error.InvalidMarkup;
                stack[depth] = cur;
                depth += 1;
                cur.emphasis = if (extractAttr(tag, "level")) |lvl| parseEmphasisLevel(lvl) else 1.35;
            } else if (strict) {
                return error.InvalidMarkup;
            }

            i = close + 1;
            text_start = i;
            continue;
        }
        i += 1;
    }

    if (strict and depth != 0) return error.InvalidMarkup;

    if (text_start < input.len) {
        try spans.append(allocator, .{
            .kind = .text,
            .content = input[text_start..],
            .rate_scale = cur.rate,
            .pitch_semitones = cur.pitch,
            .emphasis = cur.emphasis,
            .volume_scale = cur.volume,
        });
    }
    return spans.toOwnedSlice(allocator);
}

fn tagMatches(tag: []const u8, name: []const u8) bool {
    if (tag.len < name.len) return false;
    if (!std.ascii.eqlIgnoreCase(tag[0..name.len], name)) return false;
    if (tag.len == name.len) return true;
    const next = tag[name.len];
    return std.ascii.isWhitespace(next) or next == '/';
}

fn parseEmphasisLevel(s: []const u8) f32 {
    if (std.ascii.eqlIgnoreCase(s, "strong")) return 1.45;
    if (std.ascii.eqlIgnoreCase(s, "moderate")) return 1.28;
    if (std.ascii.eqlIgnoreCase(s, "reduced")) return 0.82;
    if (std.ascii.eqlIgnoreCase(s, "none")) return 1.0;
    return 1.35;
}

fn extractAttr(tag: []const u8, attr_name: []const u8) ?[]const u8 {
    var pos: usize = 0;
    while (std.mem.indexOfPos(u8, tag, pos, attr_name)) |idx| {
        const at_boundary = (idx == 0 or std.ascii.isWhitespace(tag[idx - 1]));
        const after_name = idx + attr_name.len;
        if (at_boundary and after_name < tag.len and tag[after_name] == '=') {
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
    const v = parseFirstFloat(s) orelse return null;
    if (std.mem.indexOfScalar(u8, s, '%') != null) {
        // W3C SSML relative percentage pitch: +10% -> ratio 1.10 -> 12*log2(1.10) semitones
        const ratio = std.math.clamp(1.0 + v / 100.0, 0.25, 4.0);
        return @floatCast(12.0 * std.math.log2(ratio));
    }
    return v;
}

fn parseVolumeAttr(s: []const u8) ?f32 {
    if (std.ascii.eqlIgnoreCase(s, "silent")) return 0.0;
    if (std.ascii.eqlIgnoreCase(s, "x-soft")) return 0.55;
    if (std.ascii.eqlIgnoreCase(s, "soft")) return 0.75;
    if (std.ascii.eqlIgnoreCase(s, "medium") or std.ascii.eqlIgnoreCase(s, "default")) return 1.0;
    if (std.ascii.eqlIgnoreCase(s, "loud")) return 1.25;
    if (std.ascii.eqlIgnoreCase(s, "x-loud")) return 1.45;
    const v = parseFirstFloat(s) orelse return null;
    if (std.mem.indexOf(u8, s, "dB") != null or std.mem.indexOf(u8, s, "db") != null) {
        return std.math.pow(f32, 10.0, std.math.clamp(v, -24.0, 12.0) / 20.0);
    }
    if (std.mem.indexOfScalar(u8, s, '%') != null) return v / 100.0;
    return v;
}

fn parseBreakDurationMs(tag: []const u8) ?u32 {
    if (extractAttr(tag, "time")) |tv| {
        return parseDurationValueMs(tv);
    }
    if (extractAttr(tag, "strength")) |sv| {
        if (std.ascii.eqlIgnoreCase(sv, "none")) return 0;
        if (std.ascii.eqlIgnoreCase(sv, "x-weak")) return 100;
        if (std.ascii.eqlIgnoreCase(sv, "weak")) return 180;
        if (std.ascii.eqlIgnoreCase(sv, "medium")) return 300;
        if (std.ascii.eqlIgnoreCase(sv, "strong")) return 550;
        if (std.ascii.eqlIgnoreCase(sv, "x-strong")) return 850;
    }
    // Shorthand `<pause 350ms>` or `<pause 1.2s>` or `<pause 350>`
    const after_name = if (std.mem.startsWith(u8, tag, "pause")) tag[5..] else if (std.mem.startsWith(u8, tag, "break")) tag[5..] else tag;
    return parseDurationValueMs(after_name);
}

fn parseDurationValueMs(s: []const u8) ?u32 {
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (std.ascii.isDigit(s[i]) or ((s[i] == '-' or s[i] == '+') and i + 1 < s.len and std.ascii.isDigit(s[i + 1]))) {
            var j = i + 1;
            while (j < s.len and (std.ascii.isDigit(s[j]) or s[j] == '.')) j += 1;
            const val = std.fmt.parseFloat(f32, s[i..j]) catch return null;
            if (val <= 0 or !std.math.isFinite(val)) return null;
            const unit = std.mem.trimStart(u8, s[j..], " \t");
            if (unit.len >= 2 and std.ascii.eqlIgnoreCase(unit[0..2], "ms")) {
                return @intFromFloat(@min(val, 5000.0));
            }
            if (unit.len >= 1 and (unit[0] == 's' or unit[0] == 'S') and (unit.len == 1 or !std.ascii.isAlphabetic(unit[1]))) {
                return @intFromFloat(@min(val * 1000.0, 5000.0));
            }
            return @intFromFloat(@min(val, 5000.0));
        }
    }
    return null;
}

/// Strip SSML tags and Misaki `[word](/ipa/)` annotations into clean human-readable caption text
/// suitable for WebVTT / SubRip subtitles.
pub fn stripMarkup(allocator: std.mem.Allocator, input: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < input.len) {
        if (input[i] == '[') {
            if (std.mem.indexOfPos(u8, input, i + 1, "](/")) |mid| {
                if (std.mem.indexOfPos(u8, input, mid + 3, "/)")) |end| {
                    try out.appendSlice(allocator, input[i + 1 .. mid]);
                    i = end + 2;
                    continue;
                }
            }
        }
        if (input[i] == '<') {
            if (std.mem.indexOfScalarPos(u8, input, i + 1, '>')) |close| {
                const tag = std.mem.trim(u8, input[i + 1 .. close], " \t");
                if (tagMatches(tag, "sub")) {
                    if (std.mem.indexOfPos(u8, input, close + 1, "</sub>")) |end_sub| {
                        const display = extractAttr(tag, "alias") orelse input[close + 1 .. end_sub];
                        try out.appendSlice(allocator, display);
                        i = end_sub + 6;
                        continue;
                    }
                }
                if (tagMatches(tag, "pause") or tagMatches(tag, "break") or tagMatches(tag, "/p") or tagMatches(tag, "/s")) {
                    if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) {
                        try out.append(allocator, ' ');
                    }
                }
                i = close + 1;
                continue;
            }
        }
        if (std.ascii.isWhitespace(input[i])) {
            if (out.items.len > 0 and out.items[out.items.len - 1] != ' ') {
                try out.append(allocator, ' ');
            }
        } else {
            try out.append(allocator, input[i]);
        }
        i += 1;
    }

    const trimmed = std.mem.trim(u8, out.items, " ");
    const res = try allocator.dupe(u8, trimmed);
    out.deinit(allocator);
    return res;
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

    // Regression: `<pause 300>` must be 300ms (not 5000ms from 's' in "pause"), and W3C break strength works
    const pspans = try parseMarkup(a, "<pause 300><break time=\"1.5s\"/><break strength=\"strong\"/><break strength=\"none\"/>", true);
    defer a.free(pspans);
    try std.testing.expectEqual(@as(usize, 3), pspans.len);
    try std.testing.expectEqual(@as(u32, 300), pspans[0].pause_ms);
    try std.testing.expectEqual(@as(u32, 1500), pspans[1].pause_ms);
    try std.testing.expectEqual(@as(u32, 550), pspans[2].pause_ms);

    const stripped = try stripMarkup(a, "<speak>Hail [Q'nqüra](/kənˈkjʊəɹə/)!<break time=\"300ms\"/><sub alias=\"Settlers Three\">S3</sub></speak>");
    defer a.free(stripped);
    try std.testing.expectEqualStrings("Hail Q'nqüra! Settlers Three", stripped);

    // W3C `<p>`, `<s>`, `<emphasis level="...">`, percentage pitch, and strict balance checks
    const vspans = try parseMarkup(a, "<speak><p><s><prosody volume=\"soft\" pitch=\"+100%\"><emphasis level=\"strong\">Quiet.</emphasis></prosody></s></p></speak>", true);
    defer a.free(vspans);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), vspans[0].volume_scale, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), vspans[0].pitch_semitones, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 1.45), vspans[0].emphasis, 1e-4);
    try std.testing.expectEqual(@as(u32, 240), vspans[1].pause_ms);
    try std.testing.expectEqual(@as(u32, 450), vspans[2].pause_ms);

    // Unclosed tag and unknown prefix-colliding tag (`<subject>`) must fail strict mode
    try std.testing.expectError(error.InvalidMarkup, parseMarkup(a, "<prosody rate=\"90%\">unclosed", true));
    try std.testing.expectError(error.InvalidMarkup, parseMarkup(a, "<subject>hi</subject>", true));

    // Paragraph tags must leave spaces between sentences in stripped captions
    const pstrip = try stripMarkup(a, "<p>First.</p><p>Second.</p>");
    defer a.free(pstrip);
    try std.testing.expectEqualStrings("First. Second.", pstrip);
}
