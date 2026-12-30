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
    volume_scale: f32 = 1.0,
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
    if (raw_text.len > normalize.max_input_bytes) return error.TextTooLarge;

    // Parse markup FIRST so multi-sentence `<prosody>` / `<rate>` / `<pitch>` / `<emphasis>`
    // / `<speak>` tags span clauses cleanly without breaking nesting or strict validation.
    const spans = try markup.parseMarkup(allocator, raw_text, opts.strict_markup);
    defer allocator.free(spans);

    var segments: std.ArrayList(PhonemeSegment) = .empty;
    errdefer {
        for (segments.items) |s| allocator.free(s.ipa);
        segments.deinit(allocator);
    }
    var full_ipa: std.ArrayList(u8) = .empty;
    errdefer full_ipa.deinit(allocator);

    for (spans) |span| {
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
                errdefer allocator.free(ipa);
                if (full_ipa.items.len > 0 and ipa.len > 0) try full_ipa.append(allocator, ' ');
                try full_ipa.appendSlice(allocator, ipa);
                try segments.append(allocator, .{
                    .ipa = ipa,
                    .intonation = .continuation,
                    .pause_after_ms = 0,
                    .rate_scale = span.rate_scale,
                    .pitch_semitones = span.pitch_semitones,
                    .emphasis = span.emphasis,
                    .volume_scale = span.volume_scale,
                });
            },
            .spell_out => {
                const ipa = try spellOutToIpa(allocator, span.content, opts.locale);
                if (ipa.len > 0) {
                    errdefer allocator.free(ipa);
                    if (full_ipa.items.len > 0) try full_ipa.append(allocator, ' ');
                    try full_ipa.appendSlice(allocator, ipa);
                    try segments.append(allocator, .{
                        .ipa = ipa,
                        .intonation = .continuation,
                        .pause_after_ms = 0,
                        .rate_scale = span.rate_scale * 0.92,
                        .pitch_semitones = span.pitch_semitones,
                        .emphasis = span.emphasis,
                        .volume_scale = span.volume_scale,
                    });
                } else {
                    allocator.free(ipa);
                }
            },
            .text => {
                const norm = try normalize.normalizeText(allocator, span.content, opts.locale);
                defer allocator.free(norm);
                const clauses = try normalize.splitClauses(allocator, norm, opts.max_clause_chars);
                defer {
                    for (clauses) |c| allocator.free(c.text);
                    allocator.free(clauses);
                }
                for (clauses) |clause| {
                    const ipa = try textSpanToIpa(allocator, clause.text, opts);
                    if (ipa.len > 0) {
                        errdefer allocator.free(ipa);
                        if (full_ipa.items.len > 0) try full_ipa.append(allocator, ' ');
                        try full_ipa.appendSlice(allocator, ipa);
                        try segments.append(allocator, .{
                            .ipa = ipa,
                            .intonation = clause.intonation,
                            .pause_after_ms = clause.pause_after_ms,
                            .rate_scale = span.rate_scale,
                            .pitch_semitones = span.pitch_semitones,
                            .emphasis = span.emphasis,
                            .volume_scale = span.volume_scale,
                        });
                    } else {
                        allocator.free(ipa);
                    }
                }
            },
        }
    }

    return .{
        .segments = try segments.toOwnedSlice(allocator),
        .full_ipa = try full_ipa.toOwnedSlice(allocator),
    };
}

fn spellOutToIpa(allocator: std.mem.Allocator, content: []const u8, locale: Locale) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    var idx: usize = 0;
    while (idx < content.len) {
        const rem = content[idx..];
        // Handle German & French UTF-8 special letters in `<say-as interpret-as="characters">`
        if (locale == .de) {
            const de_sym: ?struct { len: usize, ipa: []const u8 } =
                if (std.mem.startsWith(u8, rem, "ä") or std.mem.startsWith(u8, rem, "Ä")) .{ .len = 2, .ipa = "ɛː" } else if (std.mem.startsWith(u8, rem, "ö") or std.mem.startsWith(u8, rem, "Ö")) .{ .len = 2, .ipa = "øː" } else if (std.mem.startsWith(u8, rem, "ü") or std.mem.startsWith(u8, rem, "Ü")) .{ .len = 2, .ipa = "yː" } else if (std.mem.startsWith(u8, rem, "ß")) .{ .len = 2, .ipa = "ɛsˈtsɛt" } else null;
            if (de_sym) |ds| {
                if (out.items.len > 0) try out.append(allocator, ' ');
                try out.appendSlice(allocator, ds.ipa);
                idx += ds.len;
                continue;
            }
        } else if (locale == .fr) {
            const fr_sym: ?struct { len: usize, ipa: []const u8 } =
                if (std.mem.startsWith(u8, rem, "é") or std.mem.startsWith(u8, rem, "É")) .{ .len = 2, .ipa = "e" } else if (std.mem.startsWith(u8, rem, "è") or std.mem.startsWith(u8, rem, "ê") or std.mem.startsWith(u8, rem, "È") or std.mem.startsWith(u8, rem, "Ê")) .{ .len = 2, .ipa = "ɛ" } else if (std.mem.startsWith(u8, rem, "ç") or std.mem.startsWith(u8, rem, "Ç")) .{ .len = 2, .ipa = "se" } else null;
            if (fr_sym) |fs| {
                if (out.items.len > 0) try out.append(allocator, ' ');
                try out.appendSlice(allocator, fs.ipa);
                idx += fs.len;
                continue;
            }
        }

        const c = content[idx];
        idx += 1;
        const lc = std.ascii.toLower(c);
        const sym: ?[]const u8 = switch (locale) {
            .en => switch (lc) {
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
                '.' => "dɑːt",
                else => null,
            },
            .de => switch (lc) {
                'a' => "aː",
                'b' => "beː",
                'c' => "tseː",
                'd' => "deː",
                'e' => "eː",
                'f' => "ɛf",
                'g' => "ɡeː",
                'h' => "haː",
                'i' => "iː",
                'j' => "jɔt",
                'k' => "kaː",
                'l' => "ɛl",
                'm' => "ɛm",
                'n' => "ɛn",
                'o' => "oː",
                'p' => "peː",
                'q' => "kuː",
                'r' => "ɛʁ",
                's' => "ɛs",
                't' => "teː",
                'u' => "uː",
                'v' => "faʊ",
                'w' => "veː",
                'x' => "ɪks",
                'y' => "ˈʏpsɪlɔn",
                'z' => "tsɛt",
                '0' => "nʊl",
                '1' => "aɪns",
                '2' => "tsvaɪ",
                '3' => "dʁaɪ",
                '4' => "fiːɐ",
                '5' => "fʏnf",
                '6' => "zɛks",
                '7' => "ˈziːbən",
                '8' => "axt",
                '9' => "nɔʏn",
                '.' => "pʊŋkt",
                else => null,
            },
            .fr => switch (lc) {
                'a' => "a",
                'b' => "be",
                'c' => "se",
                'd' => "de",
                'e' => "ø",
                'f' => "ɛf",
                'g' => "ʒe",
                'h' => "aʃ",
                'i' => "i",
                'j' => "ʒi",
                'k' => "ka",
                'l' => "ɛl",
                'm' => "ɛm",
                'n' => "ɛn",
                'o' => "o",
                'p' => "pe",
                'q' => "ky",
                'r' => "ɛʁ",
                's' => "ɛs",
                't' => "te",
                'u' => "y",
                'v' => "ve",
                'w' => "dubləve",
                'x' => "iks",
                'y' => "iɡʁɛk",
                'z' => "zɛd",
                '0' => "zeʁo",
                '1' => "œ̃",
                '2' => "dø",
                '3' => "tʁwa",
                '4' => "katʁ",
                '5' => "sɛ̃k",
                '6' => "sis",
                '7' => "sɛt",
                '8' => "ɥit",
                '9' => "nœf",
                '.' => "pwɛ̃",
                else => null,
            },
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
    // Try undoubling final consonant (e.g. "planning" -> "plan", "biggest" -> "big")
    if (stem.len >= 3 and stem[stem.len - 1] == stem[stem.len - 2]) {
        if (lookupLexicons(stem[0 .. stem.len - 1], opts)) |hit| return hit;
    }
    // Try restoring final 'y' from 'i' (e.g. "happier" -> "happy", "heavily" -> "heavy")
    if (stem.len >= 3 and stem[stem.len - 1] == 'i') {
        const with_y = try std.fmt.allocPrint(allocator, "{s}y", .{stem[0 .. stem.len - 1]});
        defer allocator.free(with_y);
        if (lookupLexicons(with_y, opts)) |hit| return hit;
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
    // -ies plural/3sg ("armies" -> "army" + /z/) and -ied past ("carried" -> "carry" + /d/)
    if (lower.len >= 5 and std.mem.endsWith(u8, lower, "ies")) {
        const y_stem = try std.fmt.allocPrint(allocator, "{s}y", .{lower[0 .. lower.len - 3]});
        defer allocator.free(y_stem);
        if (lookupLexicons(y_stem, opts)) |s_ipa| {
            return try std.fmt.allocPrint(allocator, "{s}z", .{s_ipa});
        }
    }
    if (lower.len >= 5 and std.mem.endsWith(u8, lower, "ied")) {
        const y_stem = try std.fmt.allocPrint(allocator, "{s}y", .{lower[0 .. lower.len - 3]});
        defer allocator.free(y_stem);
        if (lookupLexicons(y_stem, opts)) |s_ipa| {
            return try std.fmt.allocPrint(allocator, "{s}d", .{s_ipa});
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
    // Productive English prefixes (`un-`, `re-`, `dis-`, `over-`, `under-`)
    const prefixes = [_]struct { pre: []const u8, ipa: []const u8 }{
        .{ .pre = "under", .ipa = "ˌʌndəɹ" },
        .{ .pre = "over", .ipa = "ˌoʊvəɹ" },
        .{ .pre = "dis", .ipa = "dɪs" },
        .{ .pre = "un", .ipa = "ʌn" },
        .{ .pre = "re", .ipa = "ɹiː" },
    };
    for (prefixes) |p| {
        if (lower.len >= p.pre.len + 3 and std.mem.startsWith(u8, lower, p.pre)) {
            if (lookupLexicons(lower[p.pre.len..], opts)) |s_ipa| {
                return try std.fmt.allocPrint(allocator, "{s}{s}", .{ p.ipa, s_ipa });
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
            // Linking Fugenelement ('s', 'n', 'en', 'es')
            if (right.len >= 4 and (right[0] == 's' or right[0] == 'n')) {
                if (lookupLexicons(right[1..], opts)) |r_ipa| {
                    const link = if (right[0] == 's') "s" else "n";
                    return try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ l_ipa, link, r_ipa });
                }
            }
            if (right.len >= 5 and (std.mem.startsWith(u8, right, "en") or std.mem.startsWith(u8, right, "es"))) {
                if (lookupLexicons(right[2..], opts)) |r_ipa| {
                    const link = if (right[1] == 'n') "ən" else "əs";
                    return try std.fmt.allocPrint(allocator, "{s}{s}{s}", .{ l_ipa, link, r_ipa });
                }
            }
        }
    }
    return null;
}

fn isSpelledAcronym(raw_word: []const u8) bool {
    if (raw_word.len < 2 or raw_word.len > 5) return false;
    var has_vowel = false;
    for (raw_word) |c| {
        if (!std.ascii.isUpper(c)) return false;
        if (c == 'A' or c == 'E' or c == 'I' or c == 'O' or c == 'U' or c == 'Y') has_vowel = true;
    }
    if (!has_vowel) return true; // Pure-consonant ALL-CAPS (`TTS`, `CLI`, `SDK`, `NPC`, `RTS`, `HTTP`, `PCM`, `SRT`, `VTT`, `FFT`)
    const known = [_][]const u8{
        "API", "AI",  "UI",  "UX",  "IO",  "OS",   "IP",   "ID",
        "URL", "URI", "USB", "CPU", "GPU", "SSD",  "EBU",  "IPA",
        "USA", "UK",  "EU",  "FAQ", "EOF", "UUID", "SSML",
    };
    for (known) |k| {
        if (std.mem.eql(u8, raw_word, k)) return true;
    }
    return false;
}

/// Split French clitic elisions (`l'eau`, `d'or`, `c'est`, `j'ai`, `qu'il`, `jusqu'à`, `lorsqu'il`)
/// so the elided consonant and root word are phonemized independently with exact lexicon lookup.
fn tryFrenchElision(allocator: std.mem.Allocator, lower: []const u8, opts: FrontendOptions) !?[]u8 {
    const apos = std.mem.indexOfScalar(u8, lower, '\'') orelse return null;
    if (apos == 0 or apos + 1 >= lower.len) return null;
    const prefix = lower[0..apos];
    const root = lower[apos + 1 ..];
    const pre_ipa: []const u8 = if (std.mem.eql(u8, prefix, "l"))
        "l"
    else if (std.mem.eql(u8, prefix, "d"))
        "d"
    else if (std.mem.eql(u8, prefix, "n"))
        "n"
    else if (std.mem.eql(u8, prefix, "m"))
        "m"
    else if (std.mem.eql(u8, prefix, "t"))
        "t"
    else if (std.mem.eql(u8, prefix, "s") or std.mem.eql(u8, prefix, "c"))
        "s"
    else if (std.mem.eql(u8, prefix, "j"))
        "ʒ"
    else if (std.mem.eql(u8, prefix, "qu"))
        "k"
    else if (std.mem.eql(u8, prefix, "jusqu"))
        "ʒysk"
    else if (std.mem.eql(u8, prefix, "lorsqu"))
        "lɔʁsk"
    else if (std.mem.eql(u8, prefix, "puisqu"))
        "pɥisk"
    else
        return null;
    const root_ipa = if (lookupLexicons(root, opts)) |hit|
        try allocator.dupe(u8, hit)
    else
        try rules_fr.wordToIpa(allocator, root);
    defer allocator.free(root_ipa);
    return try std.fmt.allocPrint(allocator, "{s}{s}", .{ pre_ipa, root_ipa });
}

fn wordToIpa(allocator: std.mem.Allocator, raw_word: []const u8, opts: FrontendOptions) ![]u8 {
    const lower = try lexicon_mod.asciiLowerAlloc(allocator, raw_word);
    defer allocator.free(lower);

    if (lookupLexicons(lower, opts)) |hit| return allocator.dupe(u8, hit);

    if (isSpelledAcronym(raw_word)) {
        return spellOutToIpa(allocator, raw_word, opts.locale);
    }
    // Pluralized ALL-CAPS acronym (`APIs`, `URLs`, `SDKs`, `NPCs`, `GPUs`)
    if (opts.locale == .en and raw_word.len >= 3 and raw_word[raw_word.len - 1] == 's' and isSpelledAcronym(raw_word[0 .. raw_word.len - 1])) {
        const base = try spellOutToIpa(allocator, raw_word[0 .. raw_word.len - 1], opts.locale);
        defer allocator.free(base);
        return try std.fmt.allocPrint(allocator, "{s}z", .{base});
    }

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
    } else if (opts.locale == .fr) {
        if (try tryFrenchElision(allocator, lower, opts)) |el| return el;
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

    // Multi-sentence strict SSML prosody must preserve rate & pitch across clauses
    var ssml_res = try phonemize(a, "<speak><prosody rate=\"85%\" pitch=\"-2st\">First sentence. Second question?</prosody></speak>", .{
        .locale = .en,
        .strict_markup = true,
    });
    defer ssml_res.deinit(a);
    try std.testing.expectEqual(@as(usize, 2), ssml_res.segments.len);
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), ssml_res.segments[0].rate_scale, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0.85), ssml_res.segments[1].rate_scale, 1e-4);
    try std.testing.expectEqual(Intonation.interrogative, ssml_res.segments[1].intonation);

    // Locale-aware spell-out in German & French
    var de_spell = try phonemize(a, "<say-as interpret-as=\"characters\">Z3</say-as>", .{ .locale = .de });
    defer de_spell.deinit(a);
    try std.testing.expectEqualStrings("tsɛt dʁaɪ", de_spell.full_ipa);

    // UTF-8 capitalized French lexicon hit (`Égyptiens`) and English prefix/ies morphology (`armies`, `rebuild`)
    var fr_cap = try phonemize(a, "Égyptiens!", .{ .locale = .fr });
    defer fr_cap.deinit(a);
    try std.testing.expect(std.mem.indexOf(u8, fr_cap.full_ipa, "e.ʒip.sjɛ̃") != null);

    var morph = try phonemize(a, "armies rebuild", .{ .locale = .en });
    defer morph.deinit(a);
    try std.testing.expect(std.mem.indexOf(u8, morph.full_ipa, "ɹiːbɪld") != null);

    // ALL-CAPS acronyms (`API`, `TTS`, `APIs`) spell out cleanly without breaking normal ALL-CAPS words (`ROME`)
    var acro = try phonemize(a, "TTS APIs for ROME!", .{ .locale = .en });
    defer acro.deinit(a);
    try std.testing.expect(std.mem.indexOf(u8, acro.full_ipa, "tiː tiː ɛs") != null);
    try std.testing.expect(std.mem.indexOf(u8, acro.full_ipa, "eɪ piː aɪz") != null);
    try std.testing.expect(std.mem.indexOf(u8, acro.full_ipa, "ɹoʊm") != null);

    // French clitic elisions (`l'eau`, `c'est`)
    var fr_el = try phonemize(a, "L'eau, c'est bon!", .{ .locale = .fr });
    defer fr_el.deinit(a);
    try std.testing.expect(std.mem.indexOf(u8, fr_el.full_ipa, "lo") != null);
}
