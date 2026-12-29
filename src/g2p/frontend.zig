//! Unified pure-Zig G2P frontend:
//! Raw text -> Normalizer -> Clause split -> SSML-lite/IPA markup -> Lexicon + LTS -> IPA & tokens.
const std = @import("std");
const vocab = @import("vocab.zig");
const normalize = @import("normalize.zig");
const markup = @import("markup.zig");
const lexicon_mod = @import("lexicon.zig");
const rules_en = @import("rules_en.zig");
const rules_de = @import("rules_de.zig");
const rules_fr = @import("rules_fr.zig");

pub const Locale = vocab.Locale;
pub const Lexicon = lexicon_mod.Lexicon;
pub const Intonation = normalize.Intonation;

pub const PhonemeSegment = struct {
    ipa: []u8,
    intonation: Intonation = .declarative,
    pause_after_ms: u32 = 0,
    rate_scale: f32 = 1.0,
    pitch_semitones: f32 = 0.0,
    emphasis: f32 = 1.0,
};

pub const FrontendResult = struct {
    segments: []PhonemeSegment,
    full_ipa: []u8,

    pub fn deinit(self: *FrontendResult, allocator: std.mem.Allocator) void {
        for (self.segments) |seg| allocator.free(seg.ipa);
        allocator.free(self.segments);
        allocator.free(self.full_ipa);
        self.* = undefined;
    }
};

pub const FrontendOptions = struct {
    locale: Locale = .en,
    strict_markup: bool = false,
    max_clause_chars: usize = 360,
    lexicon: ?*const Lexicon = null,
    secondary_lexicon: ?*const Lexicon = null,
};

/// Convert raw text (with optional inline SSML-lite / `[word](/ipa/)` markup) into phonemized
/// segments ready for Kokoro-82M, VITS, or the built-in Formant synthesizer.
pub fn phonemize(
    allocator: std.mem.Allocator,
    raw_text: []const u8,
    opts: FrontendOptions,
) !FrontendResult {
    const norm = try normalize.normalizeText(allocator, raw_text, opts.locale);
    defer allocator.free(norm);

    const clauses = try normalize.splitClauses(allocator, norm, opts.max_clause_chars);
    defer {
        for (clauses) |c| allocator.free(c.text);
        allocator.free(clauses);
    }

    var segments: std.ArrayList(PhonemeSegment) = .empty;
    errdefer {
        for (segments.items) |s| allocator.free(s.ipa);
        segments.deinit(allocator);
    }
    var full_ipa: std.ArrayList(u8) = .empty;
    errdefer full_ipa.deinit(allocator);

    for (clauses) |clause| {
        const spans = try markup.parseMarkup(allocator, clause.text, opts.strict_markup);
        defer allocator.free(spans);

        for (spans, 0..) |span, si| {
            const is_last_span = (si + 1 == spans.len);
            switch (span.kind) {
                .pause => {
                    try segments.append(allocator, .{
                        .ipa = try allocator.dupe(u8, ""),
                        .intonation = .continuation,
                        .pause_after_ms = span.pause_ms,
                    });
                },
                .ipa => {
                    const ipa = try allocator.dupe(u8, std.mem.trim(u8, span.content, " \t"));
                    if (full_ipa.items.len > 0 and ipa.len > 0) try full_ipa.append(allocator, ' ');
                    try full_ipa.appendSlice(allocator, ipa);
                    try segments.append(allocator, .{
                        .ipa = ipa,
                        .intonation = if (is_last_span) clause.intonation else .continuation,
                        .pause_after_ms = if (is_last_span) clause.pause_after_ms else 0,
                        .rate_scale = span.rate_scale,
                        .pitch_semitones = span.pitch_semitones,
                        .emphasis = span.emphasis,
                    });
                },
                .spell_out => {
                    const ipa = try spellOutToIpa(allocator, span.content);
                    if (ipa.len > 0) {
                        if (full_ipa.items.len > 0) try full_ipa.append(allocator, ' ');
                        try full_ipa.appendSlice(allocator, ipa);
                        try segments.append(allocator, .{
                            .ipa = ipa,
                            .intonation = if (is_last_span) clause.intonation else .continuation,
                            .pause_after_ms = if (is_last_span) clause.pause_after_ms else 0,
                            .rate_scale = span.rate_scale * 0.92,
                            .pitch_semitones = span.pitch_semitones,
                            .emphasis = span.emphasis,
                        });
                    } else {
                        allocator.free(ipa);
                    }
                },
                .text => {
                    const ipa = try textSpanToIpa(allocator, span.content, opts);
                    if (ipa.len > 0) {
                        if (full_ipa.items.len > 0) try full_ipa.append(allocator, ' ');
                        try full_ipa.appendSlice(allocator, ipa);
                        try segments.append(allocator, .{
                            .ipa = ipa,
                            .intonation = if (is_last_span) clause.intonation else .continuation,
                            .pause_after_ms = if (is_last_span) clause.pause_after_ms else 0,
                            .rate_scale = span.rate_scale,
                            .pitch_semitones = span.pitch_semitones,
                            .emphasis = span.emphasis,
                        });
                    } else {
                        allocator.free(ipa);
                    }
                },
            }
        }
    }

    return .{
        .segments = try segments.toOwnedSlice(allocator),
        .full_ipa = try full_ipa.toOwnedSlice(allocator),
    };
}

fn spellOutToIpa(allocator: std.mem.Allocator, content: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (content) |c| {
        const sym: ?[]const u8 = switch (std.ascii.toLower(c)) {
            'a' => "eɪ",
            'b' => "biː",
            'c' => "siː",
            'd' => "diː",
            'e' => "iː",
            'f' => "ɛf",
            'g' => "dʒiː",
            'h' => "eɪtʃ",
            'i' => "aɪ",
            'j' => "dʒeɪ",
            'k' => "keɪ",
            'l' => "ɛl",
            'm' => "ɛm",
            'n' => "ɛn",
            'o' => "oʊ",
            'p' => "piː",
            'q' => "kjuː",
            'r' => "ɑːɹ",
            's' => "ɛs",
            't' => "tiː",
            'u' => "juː",
            'v' => "viː",
            'w' => "ˈdʌbəljuː",
            'x' => "ɛks",
            'y' => "waɪ",
            'z' => "ziː",
            '0' => "ˈzɪɹoʊ",
            '1' => "wʌn",
            '2' => "tuː",
            '3' => "θɹiː",
            '4' => "fɔːɹ",
            '5' => "faɪv",
            '6' => "sɪks",
            '7' => "ˈsɛvən",
            '8' => "eɪt",
            '9' => "naɪn",
            else => null,
        };
        if (sym) |s| {
            if (out.items.len > 0) try out.append(allocator, ' ');
            try out.appendSlice(allocator, s);
        }
    }
    return out.toOwnedSlice(allocator);
}

fn isWordByte(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c >= 0x80 or c == '\'' or c == '-';
}

fn textSpanToIpa(allocator: std.mem.Allocator, text: []const u8, opts: FrontendOptions) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < text.len) {
        if (isWordByte(text[i])) {
            var j = i;
            while (j < text.len and isWordByte(text[j])) j += 1;
            const raw_word = std.mem.trim(u8, text[i..j], "'-");
            if (raw_word.len > 0) {
                if (out.items.len > 0 and out.items[out.items.len - 1] != ' ') {
                    try out.append(allocator, ' ');
                }
                const word_ipa = try wordToIpa(allocator, raw_word, opts);
                defer allocator.free(word_ipa);
                try out.appendSlice(allocator, word_ipa);
            }
            i = j;
            continue;
        }
        const c = text[i];
        if (c == ',' or c == '.' or c == '!' or c == '?' or c == ';' or c == ':') {
            try out.append(allocator, c);
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

fn lookupLexicons(lower: []const u8, opts: FrontendOptions) ?[]const u8 {
    if (opts.lexicon) |lex| {
        if (lex.lookup(opts.locale, lower)) |hit| return hit;
    }
    if (opts.secondary_lexicon) |lex| {
        if (lex.lookup(opts.locale, lower)) |hit| return hit;
    }
    if (lexicon_mod.lookupCore(opts.locale, lower)) |hit| return hit;
    return null;
}

fn endsWithVoicelessIpa(ipa: []const u8) bool {
    if (ipa.len == 0) return false;
    const last = ipa[ipa.len - 1];
    if (last == 'p' or last == 't' or last == 'k' or last == 'f' or last == 's') return true;
    return std.mem.endsWith(u8, ipa, "θ") or std.mem.endsWith(u8, ipa, "ʃ") or std.mem.endsWith(u8, ipa, "ʧ") or std.mem.endsWith(u8, ipa, "tʃ");
}

fn endsWithSibilantIpa(ipa: []const u8) bool {
    if (ipa.len == 0) return false;
    const last = ipa[ipa.len - 1];
    if (last == 's' or last == 'z') return true;
    return std.mem.endsWith(u8, ipa, "ʃ") or std.mem.endsWith(u8, ipa, "ʒ") or std.mem.endsWith(u8, ipa, "ʧ") or std.mem.endsWith(u8, ipa, "ʤ") or std.mem.endsWith(u8, ipa, "tʃ") or std.mem.endsWith(u8, ipa, "dʒ");
}

fn endsWithAlveolarStopIpa(ipa: []const u8) bool {
    if (ipa.len == 0) return false;
    const last = ipa[ipa.len - 1];
    return last == 't' or last == 'd';
}

fn lookupEnglishStem(allocator: std.mem.Allocator, stem: []const u8, opts: FrontendOptions) !?[]const u8 {
    if (stem.len < 2) return null;
    if (lookupLexicons(stem, opts)) |hit| return hit;
    // Try restoring silent 'e' (e.g. "moving" -> "move", "raised" -> "raise")
    const with_e = try std.fmt.allocPrint(allocator, "{s}e", .{stem});
    defer allocator.free(with_e);
    if (lookupLexicons(with_e, opts)) |hit| return hit;
    // Try undoubling final consonant (e.g. "planning" -> "plan")
    if (stem.len >= 3 and stem[stem.len - 1] == stem[stem.len - 2]) {
        if (lookupLexicons(stem[0 .. stem.len - 1], opts)) |hit| return hit;
    }
    return null;
}

fn tryEnglishMorphology(allocator: std.mem.Allocator, lower: []const u8, opts: FrontendOptions) !?[]u8 {
    // Possessive 's
    if (lower.len >= 4 and std.mem.endsWith(u8, lower, "'s")) {
        const stem = lower[0 .. lower.len - 2];
        if (lookupLexicons(stem, opts)) |s_ipa| {
            const suf = if (endsWithSibilantIpa(s_ipa)) "ɪz" else if (endsWithVoicelessIpa(s_ipa)) "s" else "z";
            return try std.fmt.allocPrint(allocator, "{s}{s}", .{ s_ipa, suf });
        }
    }
    // Progressive -ing
    if (lower.len >= 5 and std.mem.endsWith(u8, lower, "ing")) {
        if (try lookupEnglishStem(allocator, lower[0 .. lower.len - 3], opts)) |s_ipa| {
            return try std.fmt.allocPrint(allocator, "{s}ɪŋ", .{s_ipa});
        }
    }
    // Past / participle -ed with /ɪd, t, d/ assimilation
    if (lower.len >= 4 and std.mem.endsWith(u8, lower, "ed")) {
        if (try lookupEnglishStem(allocator, lower[0 .. lower.len - 2], opts)) |s_ipa| {
            const suf = if (endsWithAlveolarStopIpa(s_ipa)) "ɪd" else if (endsWithVoicelessIpa(s_ipa)) "t" else "d";
            return try std.fmt.allocPrint(allocator, "{s}{s}", .{ s_ipa, suf });
        }
    }
    // Plural / 3sg -es and -s with /ɪz, s, z/ assimilation
    if (lower.len >= 4 and std.mem.endsWith(u8, lower, "es")) {
        if (lookupLexicons(lower[0 .. lower.len - 2], opts)) |s_ipa| {
            const suf = if (endsWithSibilantIpa(s_ipa)) "ɪz" else if (endsWithVoicelessIpa(s_ipa)) "s" else "z";
            return try std.fmt.allocPrint(allocator, "{s}{s}", .{ s_ipa, suf });
        }
    }
    if (lower.len >= 3 and std.mem.endsWith(u8, lower, "s") and !std.mem.endsWith(u8, lower, "ss")) {
        if (lookupLexicons(lower[0 .. lower.len - 1], opts)) |s_ipa| {
            const suf = if (endsWithSibilantIpa(s_ipa)) "ɪz" else if (endsWithVoicelessIpa(s_ipa)) "s" else "z";
            return try std.fmt.allocPrint(allocator, "{s}{s}", .{ s_ipa, suf });
        }
    }
    // Productive derivational suffixes
    const derivs = [_]struct { suf: []const u8, ipa: []const u8 }{
        .{ .suf = "ness", .ipa = "nəs" },
        .{ .suf = "ment", .ipa = "mənt" },
        .{ .suf = "less", .ipa = "ləs" },
        .{ .suf = "ful", .ipa = "fʊl" },
        .{ .suf = "est", .ipa = "ɪst" },
        .{ .suf = "ly", .ipa = "li" },
        .{ .suf = "er", .ipa = "əɹ" },
    };
    for (derivs) |d| {
        if (lower.len >= d.suf.len + 3 and std.mem.endsWith(u8, lower, d.suf)) {
            if (try lookupEnglishStem(allocator, lower[0 .. lower.len - d.suf.len], opts)) |s_ipa| {
                return try std.fmt.allocPrint(allocator, "{s}{s}", .{ s_ipa, d.ipa });
            }
        }
    }
    return null;
}

/// Split German compounds (e.g. `goldmine` -> `gold` + `mine`, `sägewerk` -> `säge` + `werk`,
/// `missionsziel` with optional linking `s`/`n`/`en` Fugenelement).
fn tryGermanCompound(allocator: std.mem.Allocator, lower: []const u8, opts: FrontendOptions) !?[]u8 {
    if (lower.len < 7) return null;
    var split: usize = 3;
    while (split + 3 <= lower.len) : (split += 1) {
        const left = lower[0..split];
        if (lookupLexicons(left, opts)) |l_ipa| {
            const right = lower[split..];
            if (lookupLexicons(right, opts)) |r_ipa| {
                return try std.fmt.allocPrint(allocator, "{s}{s}", .{ l_ipa, r_ipa });
            }
            // Linking Fugenelement ('s', 'n')
            if (right.len >= 4 and (right[0] == 's' or right[0] == 'n')) {
                if (lookupLexicons(right[1..], opts)) |r_ipa| {
                    const link = if (right[0] == 's') "s" else "n";
                    return try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ l_ipa, link, r_ipa });
                }
            }
        }
    }
    return null;
}

fn wordToIpa(allocator: std.mem.Allocator, raw_word: []const u8, opts: FrontendOptions) ![]u8 {
    const lower = try lexicon_mod.asciiLowerAlloc(allocator, raw_word);
    defer allocator.free(lower);

    if (lookupLexicons(lower, opts)) |hit| return allocator.dupe(u8, hit);

    // If hyphenated (e.g. "wood-chop"), phonemize parts separately
    if (std.mem.indexOfScalar(u8, lower, '-')) |_| {
        var combined: std.ArrayList(u8) = .empty;
        errdefer combined.deinit(allocator);
        var it = std.mem.splitScalar(u8, lower, '-');
        while (it.next()) |part| {
            if (part.len == 0) continue;
            if (combined.items.len > 0) try combined.append(allocator, ' ');
            const p_ipa = try wordToIpa(allocator, part, opts);
            defer allocator.free(p_ipa);
            try combined.appendSlice(allocator, p_ipa);
        }
        return combined.toOwnedSlice(allocator);
    }

    if (opts.locale == .en) {
        if (try tryEnglishMorphology(allocator, lower, opts)) |morph| return morph;
    } else if (opts.locale == .de) {
        if (try tryGermanCompound(allocator, lower, opts)) |comp| return comp;
    }

    return switch (opts.locale) {
        .en => rules_en.wordToIpa(allocator, lower),
        .de => rules_de.wordToIpa(allocator, lower),
        .fr => rules_fr.wordToIpa(allocator, lower),
    };
}

test "frontend phonemizes Settlers III lore, English morphology, and German compounds" {
    const a = std.testing.allocator;
    var res = try phonemize(a, "Salve, Governor! Q'nqüra watches over Settlers III. Attacking and marched!", .{ .locale = .en });
    defer res.deinit(a);
    try std.testing.expect(res.segments.len >= 2);
    try std.testing.expect(std.mem.indexOf(u8, res.full_ipa, "kənˈkjʊəɹə") != null);
    try std.testing.expect(std.mem.indexOf(u8, res.full_ipa, "ˈsalweɪ") != null);
    try std.testing.expect(std.mem.indexOf(u8, res.full_ipa, "əˈtækɪŋ") != null);
    try std.testing.expect(std.mem.indexOf(u8, res.full_ipa, "mɑːɹtʃt") != null);

    var de_res = try phonemize(a, "Goldmine und Sägewerk!", .{ .locale = .de });
    defer de_res.deinit(a);
    try std.testing.expect(std.mem.indexOf(u8, de_res.full_ipa, "ɡɔltˈmiːnə") != null);
}
