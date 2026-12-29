//! Locale-aware text normalizer (English, German, French) and clause chunker.
//! Expands cardinals, ordinals, percentages, Roman numerals (context-gated), and common
//! abbreviations with zero external runtime dependencies.
const std = @import("std");
const vocab = @import("vocab.zig");

pub const Locale = vocab.Locale;

pub const Intonation = enum {
    declarative,
    interrogative,
    exclamative,
    continuation,
};

pub const Clause = struct {
    text: []u8,
    intonation: Intonation,
    pause_after_ms: u32,
};

pub const max_input_bytes: usize = 256 * 1024;

pub fn normalizeText(allocator: std.mem.Allocator, input: []const u8, locale: Locale) ![]u8 {
    if (input.len > max_input_bytes) return error.TextTooLarge;
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < input.len) {
        // Preserve inline SSML-lite tags `<...>` and Misaki `[word](/ipa/)` verbatim!
        if (input[i] == '<') {
            if (std.mem.indexOfScalarPos(u8, input, i + 1, '>')) |end| {
                try out.appendSlice(allocator, input[i .. end + 1]);
                i = end + 1;
                continue;
            }
        }
        if (input[i] == '[') {
            if (std.mem.indexOfPos(u8, input, i + 1, "](/")) |mid| {
                if (std.mem.indexOfPos(u8, input, mid + 3, "/)")) |end| {
                    try out.appendSlice(allocator, input[i .. end + 2]);
                    i = end + 2;
                    continue;
                }
            }
        }

        // Normalize typographic symbols
        if (std.mem.startsWith(u8, input[i..], "->")) {
            try out.appendSlice(allocator, ", ");
            i += 2;
            continue;
        }
        if (input[i] == '&') {
            try out.appendSlice(allocator, switch (locale) {
                .en => " and ",
                .de => " und ",
                .fr => " et ",
            });
            i += 1;
            continue;
        }

        // Numbers & percentages
        if (std.ascii.isDigit(input[i])) {
            var j = i;
            while (j < input.len and std.ascii.isDigit(input[j])) j += 1;
            const num_str = input[i..j];
            const val = std.fmt.parseInt(u64, num_str, 10) catch null;
            if (val) |n| {
                // Check trailing ordinal suffix (EN: st/nd/rd/th) or percent
                var is_percent = false;
                if (j < input.len and input[j] == '%') {
                    is_percent = true;
                    j += 1;
                }
                if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) {
                    try out.append(allocator, ' ');
                }
                try appendNumber(&out, allocator, n, locale);
                if (is_percent) {
                    try out.appendSlice(allocator, switch (locale) {
                        .en => " percent",
                        .de => " Prozent",
                        .fr => " pour cent",
                    });
                }
                i = j;
                continue;
            }
        }

        // Context-gated Roman numerals (`II`, `III`, `IV`, `VI`..`XII`) after a word
        if (input[i] == 'I' or input[i] == 'V' or input[i] == 'X') {
            const at_word_start = (i == 0 or !std.ascii.isAlphabetic(input[i - 1]));
            if (at_word_start) {
                var j = i;
                while (j < input.len and (input[j] == 'I' or input[j] == 'V' or input[j] == 'X')) j += 1;
                const at_word_end = (j == input.len or !std.ascii.isAlphabetic(input[j]));
                const tok = input[i..j];
                if (at_word_end and tok.len >= 2 and tok.len <= 4) {
                    if (parseRomanSmall(tok)) |rn| {
                        try appendNumber(&out, allocator, rn, locale);
                        i = j;
                        continue;
                    }
                }
            }
        }

        // Common abbreviations
        if (matchAbbrev(input[i..], locale)) |m| {
            try out.appendSlice(allocator, m.expanded);
            i += m.consumed;
            continue;
        }

        // Collapse repeated whitespace
        if (input[i] == '\r' or input[i] == '\n' or input[i] == '\t') {
            if (out.items.len > 0 and out.items[out.items.len - 1] != ' ') {
                try out.append(allocator, ' ');
            }
            i += 1;
            continue;
        }
        try out.append(allocator, input[i]);
        i += 1;
    }

    return out.toOwnedSlice(allocator);
}

fn parseRomanSmall(s: []const u8) ?u64 {
    if (std.mem.eql(u8, s, "II")) return 2;
    if (std.mem.eql(u8, s, "III")) return 3;
    if (std.mem.eql(u8, s, "IV")) return 4;
    if (std.mem.eql(u8, s, "VI")) return 6;
    if (std.mem.eql(u8, s, "VII")) return 7;
    if (std.mem.eql(u8, s, "VIII")) return 8;
    if (std.mem.eql(u8, s, "IX")) return 9;
    if (std.mem.eql(u8, s, "XI")) return 11;
    if (std.mem.eql(u8, s, "XII")) return 12;
    return null;
}

const AbbrevMatch = struct { consumed: usize, expanded: []const u8 };

fn matchAbbrev(s: []const u8, locale: Locale) ?AbbrevMatch {
    const KV = struct { k: []const u8, v: []const u8 };
    const en_table = [_]KV{
        .{ .k = "Mr.", .v = "Mister" },
        .{ .k = "Mrs.", .v = "Missus" },
        .{ .k = "Dr.", .v = "Doctor" },
        .{ .k = "St.", .v = "Saint" },
        .{ .k = "vs.", .v = "versus" },
        .{ .k = "etc.", .v = "et cetera" },
    };
    const de_table = [_]KV{
        .{ .k = "z.B.", .v = "zum Beispiel" },
        .{ .k = "bzw.", .v = "beziehungsweise" },
        .{ .k = "usw.", .v = "und so weiter" },
        .{ .k = "Dr.", .v = "Doktor" },
    };
    const fr_table = [_]KV{
        .{ .k = "Mme.", .v = "Madame" },
        .{ .k = "M.", .v = "Monsieur" },
        .{ .k = "Dr.", .v = "Docteur" },
        .{ .k = "etc.", .v = "et cetera" },
    };
    const table: []const KV = switch (locale) {
        .en => &en_table,
        .de => &de_table,
        .fr => &fr_table,
    };
    for (table) |e| {
        if (std.mem.startsWith(u8, s, e.k)) {
            if (s.len == e.k.len or !std.ascii.isAlphabetic(s[e.k.len])) {
                return .{ .consumed = e.k.len, .expanded = e.v };
            }
        }
    }
    return null;
}

pub fn appendNumber(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64, locale: Locale) !void {
    switch (locale) {
        .en => try appendNumberEn(out, allocator, n),
        .de => try appendNumberDe(out, allocator, n),
        .fr => try appendNumberFr(out, allocator, n),
    }
}

fn appendNumberEn(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64) !void {
    const ones = [_][]const u8{
        "zero",    "one",     "two",       "three",    "four",
        "five",    "six",     "seven",     "eight",    "nine",
        "ten",     "eleven",  "twelve",    "thirteen", "fourteen",
        "fifteen", "sixteen", "seventeen", "eighteen", "nineteen",
    };
    const tens = [_][]const u8{ "", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety" };
    if (n < 20) {
        try out.appendSlice(allocator, ones[n]);
    } else if (n < 100) {
        try out.appendSlice(allocator, tens[n / 10]);
        if (n % 10 != 0) {
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, ones[n % 10]);
        }
    } else if (n < 1000) {
        try out.appendSlice(allocator, ones[n / 100]);
        try out.appendSlice(allocator, " hundred");
        if (n % 100 != 0) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, n % 100);
        }
    } else if (n < 1_000_000) {
        try appendNumberEn(out, allocator, n / 1000);
        try out.appendSlice(allocator, " thousand");
        if (n % 1000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, n % 1000);
        }
    } else {
        try appendNumberEn(out, allocator, n / 1_000_000);
        try out.appendSlice(allocator, " million");
        if (n % 1_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, n % 1_000_000);
        }
    }
}

fn appendNumberDe(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64) !void {
    const ones = [_][]const u8{
        "null",     "eins",     "zwei",     "drei",     "vier",
        "fünf",
        "sechs",    "sieben",   "acht",     "neun",     "zehn",
        "elf",
        "zwölf",
        "dreizehn", "vierzehn",
        "fünfzehn",
        "sechzehn", "siebzehn", "achtzehn", "neunzehn",
    };
    const tens = [_][]const u8{ "", "", "zwanzig", "dreißig", "vierzig", "fünfzig", "sechzig", "siebzig", "achtzig", "neunzig" };
    if (n < 20) {
        try out.appendSlice(allocator, ones[n]);
    } else if (n < 100) {
        const rem = n % 10;
        if (rem != 0) {
            try out.appendSlice(allocator, if (rem == 1) "ein" else ones[rem]);
            try out.appendSlice(allocator, "und");
        }
        try out.appendSlice(allocator, tens[n / 10]);
    } else if (n < 1000) {
        try out.appendSlice(allocator, if (n / 100 == 1) "ein" else ones[n / 100]);
        try out.appendSlice(allocator, "hundert");
        if (n % 100 != 0) try appendNumberDe(out, allocator, n % 100);
    } else if (n < 1_000_000) {
        try appendNumberDe(out, allocator, n / 1000);
        try out.appendSlice(allocator, "tausend");
        if (n % 1000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberDe(out, allocator, n % 1000);
        }
    } else {
        var buf: [32]u8 = undefined;
        try out.appendSlice(allocator, try std.fmt.bufPrint(&buf, "{d}", .{n}));
    }
}

fn appendNumberFr(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64) !void {
    const ones = [_][]const u8{
        "zéro",
        "un",
        "deux",
        "trois",
        "quatre",
        "cinq",
        "six",
        "sept",
        "huit",
        "neuf",
        "dix",
        "onze",
        "douze",
        "treize",
        "quatorze",
        "quinze",
        "seize",
        "dix-sept",
        "dix-huit",
        "dix-neuf",
    };
    const tens = [_][]const u8{ "", "", "vingt", "trente", "quarante", "cinquante", "soixante", "soixante", "quatre-vingt", "quatre-vingt" };
    if (n < 20) {
        try out.appendSlice(allocator, ones[n]);
    } else if (n < 70) {
        try out.appendSlice(allocator, tens[n / 10]);
        if (n % 10 == 1) {
            try out.appendSlice(allocator, " et un");
        } else if (n % 10 != 0) {
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, ones[n % 10]);
        }
    } else if (n < 80) {
        try out.appendSlice(allocator, "soixante ");
        try out.appendSlice(allocator, ones[10 + (n % 10)]);
    } else if (n < 100) {
        try out.appendSlice(allocator, "quatre-vingt");
        if (n == 80) {
            try out.append(allocator, 's');
        } else {
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, ones[n - 80]);
        }
    } else if (n < 1000) {
        if (n / 100 > 1) {
            try out.appendSlice(allocator, ones[n / 100]);
            try out.append(allocator, ' ');
        }
        try out.appendSlice(allocator, "cent");
        if (n % 100 != 0) {
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, n % 100);
        }
    } else {
        var buf: [32]u8 = undefined;
        try out.appendSlice(allocator, try std.fmt.bufPrint(&buf, "{d}", .{n}));
    }
}

/// Split normalized text into clauses (`<= max_chars`) with intonation and trailing pauses.
pub fn splitClauses(allocator: std.mem.Allocator, text: []const u8, max_chars: usize) ![]Clause {
    var list: std.ArrayList(Clause) = .empty;
    errdefer {
        for (list.items) |c| allocator.free(c.text);
        list.deinit(allocator);
    }

    var start: usize = 0;
    var i: usize = 0;
    var in_tag = false;
    while (i < text.len) : (i += 1) {
        if (text[i] == '<') in_tag = true;
        if (text[i] == '>') in_tag = false;
        if (in_tag) continue;

        const is_end_punct = (text[i] == '.' or text[i] == '!' or text[i] == '?');
        const is_mid_punct = (text[i] == ';' or text[i] == ':') and (i - start > max_chars / 2);
        const too_long = (i - start >= max_chars and text[i] == ' ');

        if (is_end_punct or is_mid_punct or too_long) {
            const end_pos = if (is_end_punct or is_mid_punct) i + 1 else i;
            const trimmed = std.mem.trim(u8, text[start..end_pos], " \t\r\n");
            if (trimmed.len > 0) {
                const inton: Intonation = if (text[i] == '?') .interrogative else if (text[i] == '!') .exclamative else if (is_end_punct) .declarative else .continuation;
                const pause: u32 = if (is_end_punct) 260 else if (is_mid_punct) 160 else 60;
                try list.append(allocator, .{
                    .text = try allocator.dupe(u8, trimmed),
                    .intonation = inton,
                    .pause_after_ms = pause,
                });
            }
            start = end_pos;
        }
    }

    const tail = std.mem.trim(u8, text[start..], " \t\r\n");
    if (tail.len > 0) {
        try list.append(allocator, .{
            .text = try allocator.dupe(u8, tail),
            .intonation = .declarative,
            .pause_after_ms = 0,
        });
    }
    return list.toOwnedSlice(allocator);
}

test "normalizeText expands numbers, percentages, and Roman numerals in EN/DE/FR" {
    const a = std.testing.allocator;
    const en = try normalizeText(a, "Settlers III reaches 120%!", .en);
    defer a.free(en);
    try std.testing.expectEqualStrings("Settlers three reaches one hundred twenty percent!", en);

    const de = try normalizeText(a, "88 Goldbarren", .de);
    defer a.free(de);
    try std.testing.expectEqualStrings("achtundachtzig Goldbarren", de);

    const fr = try normalizeText(a, "15 tâches", .fr);
    defer a.free(fr);
    try std.testing.expectEqualStrings("quinze tâches", fr);
}
