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

        // Normalize typographic symbols & UTF-8 smart punctuation
        if (std.mem.startsWith(u8, input[i..], "->")) {
            try out.appendSlice(allocator, ", ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xe2\x80\x94") or std.mem.startsWith(u8, input[i..], "\xe2\x80\x93")) {
            // em-dash (—) or en-dash (–) -> natural clause pause
            try out.appendSlice(allocator, ", ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xe2\x80\x99") or std.mem.startsWith(u8, input[i..], "\xe2\x80\x98")) {
            // smart single quotes (‘ ’) -> ASCII apostrophe
            try out.append(allocator, '\'');
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xe2\x80\x9c") or std.mem.startsWith(u8, input[i..], "\xe2\x80\x9d") or
            std.mem.startsWith(u8, input[i..], "\xe2\x80\x9e"))
        {
            // smart / German double quotes (“ ” „) -> ASCII quote
            try out.append(allocator, '"');
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xc2\xab") or std.mem.startsWith(u8, input[i..], "\xc2\xbb")) {
            // French/German guillemets (« ») -> ASCII quote
            try out.append(allocator, '"');
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xc2\xa0")) {
            // non-breaking space -> ASCII space
            try out.append(allocator, ' ');
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "\xe2\x80\xa6")) {
            // ellipsis (…)
            try out.appendSlice(allocator, "...");
            i += 3;
            continue;
        }
        // Unicode math/comparison operators (`±`, `×`, `÷`, `≈`, `≤`, `≥`)
        if (std.mem.startsWith(u8, input[i..], "±")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " plus or minus ",
                .de => " plus minus ",
                .fr => " plus ou moins ",
            });
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "×")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " times ",
                .de => " mal ",
                .fr => " fois ",
            });
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "÷")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " divided by ",
                .de => " geteilt durch ",
                .fr => " divisé par ",
            });
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "≈")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " approximately ",
                .de => " ungefähr ",
                .fr => " environ ",
            });
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "≤")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " less than or equal to ",
                .de => " kleiner gleich ",
                .fr => " inférieur ou égal à ",
            });
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, input[i..], "≥")) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " greater than or equal to ",
                .de => " größer gleich ",
                .fr => " supérieur ou égal à ",
            });
            i += 3;
            continue;
        }
        // Strip http(s):// scheme prefix on URLs so domains speak cleanly
        if (std.mem.startsWith(u8, input[i..], "https://") or std.mem.startsWith(u8, input[i..], "http://")) {
            const scheme_len: usize = if (input[i + 4] == 's') 8 else 7;
            if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) try out.append(allocator, ' ');
            i += scheme_len;
            continue;
        }
        // Spoken `@` in email addresses (`user@example.com` -> `user at example dot com`)
        if (input[i] == '@' and i > 0 and i + 1 < input.len and std.ascii.isAlphanumeric(input[i - 1]) and std.ascii.isAlphanumeric(input[i + 1])) {
            try out.appendSlice(allocator, switch (locale) {
                .en => " at ",
                .de => " at ",
                .fr => " arobase ",
            });
            i += 1;
            continue;
        }
        // Spoken domain dot (`example.com`, `zig-tts.dev` where flanked by ASCII letters and short TLD)
        if (input[i] == '.' and i > 0 and i + 2 < input.len and std.ascii.isAlphanumeric(input[i - 1]) and std.ascii.isAlphabetic(input[i + 1])) {
            var tld_end = i + 1;
            while (tld_end < input.len and std.ascii.isAlphabetic(input[tld_end])) : (tld_end += 1) {}
            const tld = input[i + 1 .. tld_end];
            if (isCommonTld(tld) and (tld_end == input.len or !std.ascii.isAlphanumeric(input[tld_end]))) {
                try out.appendSlice(allocator, switch (locale) {
                    .en => " dot ",
                    .de => " Punkt ",
                    .fr => " point ",
                });
                i += 1;
                continue;
            }
        }
        if (input[i] == '-' and i + 1 < input.len and std.ascii.isDigit(input[i + 1]) and (i == 0 or !std.ascii.isAlphanumeric(input[i - 1]))) {
            if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) try out.append(allocator, ' ');
            try out.appendSlice(allocator, switch (locale) {
                .en => "minus ",
                .de => "minus ",
                .fr => "moins ",
            });
            i += 1;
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
        if (input[i] == '#' and i + 1 < input.len and std.ascii.isDigit(input[i + 1])) {
            if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) try out.append(allocator, ' ');
            try out.appendSlice(allocator, switch (locale) {
                .en => "number ",
                .de => "Nummer ",
                .fr => "numéro ",
            });
            i += 1;
            continue;
        }

        // Currency symbols (`$50`, `$12.50`, `€20`, `€12,50`, `£10`)
        if (input[i] == '$' or std.mem.startsWith(u8, input[i..], "€") or std.mem.startsWith(u8, input[i..], "£")) {
            const is_usd = (input[i] == '$');
            const is_eur = std.mem.startsWith(u8, input[i..], "€");
            const sym_len: usize = if (is_usd) 1 else if (is_eur) 3 else 2;
            const unit_sing: []const u8 = if (is_usd) "dollar" else if (is_eur) "euro" else switch (locale) {
                .en => "pound",
                .de => "Pfund",
                .fr => "livre",
            };
            const unit_plur: []const u8 = if (is_usd) switch (locale) {
                .de => "Dollar",
                else => "dollars",
            } else if (is_eur) switch (locale) {
                .de => "Euro",
                else => "euros",
            } else switch (locale) {
                .en => "pounds",
                .de => "Pfund",
                .fr => "livres",
            };
            const dec_sep: u8 = if (locale == .en) '.' else ',';
            if (i + sym_len < input.len and std.ascii.isDigit(input[i + sym_len])) {
                var j = i + sym_len;
                var whole: u64 = 0;
                var digits: usize = 0;
                while (j < input.len and (std.ascii.isDigit(input[j]) or (input[j] == ',' and locale == .en and j + 3 < input.len and std.ascii.isDigit(input[j + 1])))) : (j += 1) {
                    if (input[j] == ',') continue;
                    if (digits < 12) whole = whole * 10 + (input[j] - '0');
                    digits += 1;
                }
                if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) try out.append(allocator, ' ');
                // Check for scale shorthand (`$1.5M`, `$2K`, `€3.2B`)
                var k_cur = j;
                var frac_start: usize = 0;
                var frac_end: usize = 0;
                if (k_cur + 1 < input.len and (input[k_cur] == '.' or input[k_cur] == dec_sep) and std.ascii.isDigit(input[k_cur + 1])) {
                    frac_start = k_cur + 1;
                    k_cur += 1;
                    while (k_cur < input.len and std.ascii.isDigit(input[k_cur])) : (k_cur += 1) {}
                    frac_end = k_cur;
                }
                const scale_char: u8 = if (k_cur < input.len) std.ascii.toUpper(input[k_cur]) else 0;
                const has_scale = (scale_char == 'K' or scale_char == 'M' or scale_char == 'B') and
                    (k_cur + 1 == input.len or !std.ascii.isAlphanumeric(input[k_cur + 1]));
                if (has_scale) {
                    try appendNumber(&out, allocator, whole, locale);
                    if (frac_end > frac_start) {
                        try out.appendSlice(allocator, switch (locale) {
                            .en => " point",
                            .de => " Komma",
                            .fr => " virgule",
                        });
                        for (input[frac_start..@min(frac_end, frac_start + 4)]) |dc| {
                            try out.append(allocator, ' ');
                            try appendNumber(&out, allocator, dc - '0', locale);
                        }
                    }
                    const scale_word: []const u8 = switch (scale_char) {
                        'K' => switch (locale) {
                            .en => " thousand ",
                            .de => " tausend ",
                            .fr => " mille ",
                        },
                        'M' => switch (locale) {
                            .en => " million ",
                            .de => " Millionen ",
                            .fr => " millions ",
                        },
                        else => switch (locale) {
                            .en => " billion ",
                            .de => " Milliarden ",
                            .fr => " milliards ",
                        },
                    };
                    try out.appendSlice(allocator, scale_word);
                    try out.appendSlice(allocator, unit_plur);
                    i = k_cur + 1;
                    continue;
                }
                try appendNumber(&out, allocator, whole, locale);
                try out.append(allocator, ' ');
                try out.appendSlice(allocator, if (whole == 1) unit_sing else unit_plur);
                if (j + 2 < input.len and (input[j] == '.' or input[j] == dec_sep) and std.ascii.isDigit(input[j + 1]) and std.ascii.isDigit(input[j + 2])) {
                    const cents: u64 = @as(u64, input[j + 1] - '0') * 10 + @as(u64, input[j + 2] - '0');
                    j += 3;
                    if (cents > 0) {
                        try out.appendSlice(allocator, switch (locale) {
                            .en => " and ",
                            .de => " und ",
                            .fr => " et ",
                        });
                        try appendNumber(&out, allocator, cents, locale);
                        try out.appendSlice(allocator, switch (locale) {
                            .en => if (cents == 1) " cent" else " cents",
                            .de => " Cent",
                            .fr => if (cents == 1) " centime" else " centimes",
                        });
                    }
                }
                i = j;
                continue;
            }
        }

        // Semver version prefix (`v1.2.3`, `v2.0` -> `version one point two point three`)
        if ((input[i] == 'v' or input[i] == 'V') and (i == 0 or !std.ascii.isAlphanumeric(input[i - 1])) and
            i + 3 < input.len and std.ascii.isDigit(input[i + 1]))
        {
            var j = i + 1;
            var dot_count: usize = 0;
            while (j < input.len and (std.ascii.isDigit(input[j]) or (input[j] == '.' and j + 1 < input.len and std.ascii.isDigit(input[j + 1])))) : (j += 1) {
                if (input[j] == '.') dot_count += 1;
            }
            if (dot_count >= 1 and (j == input.len or !std.ascii.isAlphanumeric(input[j]))) {
                if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) try out.append(allocator, ' ');
                try out.appendSlice(allocator, switch (locale) {
                    .en => "version ",
                    .de => "Version ",
                    .fr => "version ",
                });
                const point_w = switch (locale) {
                    .en => " point ",
                    .de => " Punkt ",
                    .fr => " point ",
                };
                var p = i + 1;
                var first_part = true;
                while (p < j) {
                    var q = p;
                    var part_num: u64 = 0;
                    while (q < j and std.ascii.isDigit(input[q])) : (q += 1) {
                        if (q - p < 9) part_num = part_num * 10 + (input[q] - '0');
                    }
                    if (!first_part) try out.appendSlice(allocator, point_w);
                    try appendNumber(&out, allocator, part_num, locale);
                    first_part = false;
                    p = if (q < j and input[q] == '.') q + 1 else q;
                }
                i = j;
                continue;
            }
        }

        // Numbers, thousands separators (`1,250`), times (`14:30`), decimals (`3.14`), ordinals (`21st`), & percentages
        if (std.ascii.isDigit(input[i])) {
            var j = i;
            var whole: u64 = 0;
            var digits: usize = 0;
            var had_comma = false;
            var ok_num = true;
            while (j < input.len) : (j += 1) {
                if (std.ascii.isDigit(input[j])) {
                    if (digits < 12) {
                        whole = whole * 10 + (input[j] - '0');
                    } else {
                        ok_num = false;
                    }
                    digits += 1;
                } else if (input[j] == ',' and j + 3 < input.len and std.ascii.isDigit(input[j + 1]) and std.ascii.isDigit(input[j + 2]) and std.ascii.isDigit(input[j + 3])) {
                    had_comma = true;
                    continue;
                } else {
                    break;
                }
            }
            if (ok_num and digits > 0) {
                if (out.items.len > 0 and !std.ascii.isWhitespace(out.items[out.items.len - 1])) {
                    try out.append(allocator, ' ');
                }
                // ISO Date (`YYYY-MM-DD`, e.g. `2026-12-29`)
                if (!had_comma and digits == 4 and whole >= 1600 and whole <= 2199 and j + 6 <= input.len and
                    input[j] == '-' and std.ascii.isDigit(input[j + 1]) and std.ascii.isDigit(input[j + 2]) and
                    input[j + 3] == '-' and std.ascii.isDigit(input[j + 4]) and std.ascii.isDigit(input[j + 5]) and
                    (j + 6 == input.len or !std.ascii.isDigit(input[j + 6])))
                {
                    const month: u64 = @as(u64, input[j + 1] - '0') * 10 + @as(u64, input[j + 2] - '0');
                    const day: u64 = @as(u64, input[j + 4] - '0') * 10 + @as(u64, input[j + 5] - '0');
                    if (month >= 1 and month <= 12 and day >= 1 and day <= 31) {
                        try appendIsoDate(&out, allocator, whole, month, day, locale);
                        i = j + 6;
                        continue;
                    }
                }
                // Time (`HH:MM` with optional `AM`/`PM`)
                if (whole <= 23 and j + 2 < input.len and input[j] == ':' and std.ascii.isDigit(input[j + 1]) and std.ascii.isDigit(input[j + 2]) and (j + 3 == input.len or !std.ascii.isDigit(input[j + 3]))) {
                    const mins: u64 = @as(u64, input[j + 1] - '0') * 10 + @as(u64, input[j + 2] - '0');
                    if (mins < 60) {
                        var k = j + 3;
                        const k_sp = if (k < input.len and input[k] == ' ') k + 1 else k;
                        const has_ampm = (locale == .en and k_sp + 2 <= input.len and
                            (std.ascii.eqlIgnoreCase(input[k_sp .. k_sp + 2], "am") or std.ascii.eqlIgnoreCase(input[k_sp .. k_sp + 2], "pm")) and
                            (k_sp + 2 == input.len or !std.ascii.isAlphabetic(input[k_sp + 2])));
                        try appendNumber(&out, allocator, whole, locale);
                        if (locale == .de) {
                            try out.appendSlice(allocator, " Uhr");
                            if (mins > 0) {
                                try out.append(allocator, ' ');
                                try appendNumber(&out, allocator, mins, locale);
                            }
                        } else if (locale == .fr) {
                            try out.appendSlice(allocator, if (whole == 1) " heure" else " heures");
                            if (mins > 0) {
                                try out.append(allocator, ' ');
                                try appendNumber(&out, allocator, mins, locale);
                            }
                        } else if (mins == 0 and !has_ampm) {
                            try out.appendSlice(allocator, " o'clock");
                        } else if (mins > 0) {
                            if (mins < 10) try out.appendSlice(allocator, " oh ") else try out.append(allocator, ' ');
                            try appendNumber(&out, allocator, mins, locale);
                        }
                        if (has_ampm) {
                            const is_am = (input[k_sp] == 'a' or input[k_sp] == 'A');
                            try out.appendSlice(allocator, if (is_am) " A M" else " P M");
                            k = k_sp + 2;
                        }
                        i = k;
                        continue;
                    }
                }
                // Number range (`10-20` or `10–20` -> `ten to twenty` / `zehn bis zwanzig` / `dix à vingt`)
                if (!had_comma and j + 1 < input.len) {
                    const dash_len: usize = if (input[j] == '-') 1 else if (std.mem.startsWith(u8, input[j..], "\xe2\x80\x93")) 3 else 0;
                    if (dash_len > 0 and j + dash_len < input.len and std.ascii.isDigit(input[j + dash_len])) {
                        var k = j + dash_len;
                        var rhs: u64 = 0;
                        var rhs_digits: usize = 0;
                        while (k < input.len and std.ascii.isDigit(input[k])) : (k += 1) {
                            if (rhs_digits < 12) rhs = rhs * 10 + (input[k] - '0');
                            rhs_digits += 1;
                        }
                        if (rhs_digits > 0 and rhs_digits <= 12 and (k == input.len or input[k] != '-')) {
                            try appendNumber(&out, allocator, whole, locale);
                            try out.appendSlice(allocator, switch (locale) {
                                .en => " to ",
                                .de => " bis ",
                                .fr => " à ",
                            });
                            try appendNumber(&out, allocator, rhs, locale);
                            i = k;
                            continue;
                        }
                    }
                }
                // Common fractions (`1/2`, `1/3`, `2/3`, `1/4`, `3/4`)
                if (!had_comma and j + 1 < input.len and input[j] == '/' and std.ascii.isDigit(input[j + 1]) and (j + 2 == input.len or !std.ascii.isDigit(input[j + 2]))) {
                    const denom: u64 = input[j + 1] - '0';
                    if (matchFraction(whole, denom, locale)) |frac_text| {
                        try out.appendSlice(allocator, frac_text);
                        i = j + 2;
                        continue;
                    }
                }
                // Decimal (`3.14` in all locales, or `3,14` / `12,5` in DE/FR) with trailing `%` or unit suffix
                const is_dec_sep = (j + 1 < input.len and std.ascii.isDigit(input[j + 1]) and
                    (input[j] == '.' or (locale != .en and input[j] == ',')));
                if (is_dec_sep) {
                    try appendNumber(&out, allocator, whole, locale);
                    try out.appendSlice(allocator, switch (locale) {
                        .en => " point",
                        .de => " Komma",
                        .fr => " virgule",
                    });
                    j += 1;
                    while (j < input.len and std.ascii.isDigit(input[j])) : (j += 1) {
                        try out.append(allocator, ' ');
                        try appendNumber(&out, allocator, input[j] - '0', locale);
                    }
                    if (j < input.len and input[j] == '%') {
                        try out.appendSlice(allocator, switch (locale) {
                            .en => " percent",
                            .de => " Prozent",
                            .fr => " pour cent",
                        });
                        j += 1;
                    } else if (matchUnitSuffix(input[j..], false, locale)) |u| {
                        try out.append(allocator, ' ');
                        try out.appendSlice(allocator, u.expanded);
                        j += u.consumed;
                    }
                    i = j;
                    continue;
                }
                // French ordinals (`1er`, `1re`, `1ère`, `2e`, `3e`, `2ème`)
                if (locale == .fr and !had_comma and whole >= 1 and whole <= 100 and j < input.len) {
                    if (whole == 1 and std.mem.startsWith(u8, input[j..], "er") and (j + 2 == input.len or !std.ascii.isAlphabetic(input[j + 2]))) {
                        try out.appendSlice(allocator, "premier");
                        i = j + 2;
                        continue;
                    }
                    if (whole == 1 and std.mem.startsWith(u8, input[j..], "ère") and (j + 4 == input.len or !std.ascii.isAlphabetic(input[j + 4]))) {
                        try out.appendSlice(allocator, "première");
                        i = j + 4;
                        continue;
                    }
                    if (whole >= 2 and std.mem.startsWith(u8, input[j..], "ème") and (j + 4 == input.len or !std.ascii.isAlphabetic(input[j + 4]))) {
                        try appendOrdinalFr(&out, allocator, whole);
                        i = j + 4;
                        continue;
                    }
                    if (whole >= 2 and input[j] == 'e' and (j + 1 == input.len or !std.ascii.isAlphabetic(input[j + 1]))) {
                        try appendOrdinalFr(&out, allocator, whole);
                        i = j + 1;
                        continue;
                    }
                }
                // English ordinal (`1st`, `2nd`, `3rd`, `4th`, `21st`)
                if (locale == .en and j + 2 <= input.len) {
                    const suf = input[j .. j + 2];
                    const end_boundary = (j + 2 == input.len or !std.ascii.isAlphabetic(input[j + 2]));
                    if (end_boundary and (std.ascii.eqlIgnoreCase(suf, "st") or std.ascii.eqlIgnoreCase(suf, "nd") or std.ascii.eqlIgnoreCase(suf, "rd") or std.ascii.eqlIgnoreCase(suf, "th"))) {
                        try appendOrdinalEn(&out, allocator, whole);
                        i = j + 2;
                        continue;
                    }
                }
                // Multiplier (`3x` -> `three times` / `drei mal` / `trois fois`)
                if (!had_comma and j < input.len and (input[j] == 'x' or input[j] == 'X') and (j + 1 == input.len or !std.ascii.isAlphanumeric(input[j + 1]))) {
                    try appendNumber(&out, allocator, whole, locale);
                    try out.appendSlice(allocator, switch (locale) {
                        .en => " times",
                        .de => " mal",
                        .fr => " fois",
                    });
                    i = j + 1;
                    continue;
                }
                var is_percent = false;
                if (j < input.len and input[j] == '%') {
                    is_percent = true;
                    j += 1;
                }
                const unit_opt = if (!is_percent) matchUnitSuffix(input[j..], whole == 1, locale) else null;
                if (locale == .en and !had_comma and !is_percent and unit_opt == null and digits == 4 and whole >= 1600 and whole <= 2099) {
                    try appendYearEn(&out, allocator, whole);
                } else {
                    try appendNumber(&out, allocator, whole, locale);
                }
                if (is_percent) {
                    try out.appendSlice(allocator, switch (locale) {
                        .en => " percent",
                        .de => " Prozent",
                        .fr => " pour cent",
                    });
                } else if (unit_opt) |u| {
                    try out.append(allocator, ' ');
                    try out.appendSlice(allocator, u.expanded);
                    j += u.consumed;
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

        // Common abbreviations (word-start boundary required so e.g. "COM." never matches "M.")
        if (i == 0 or !std.ascii.isAlphabetic(input[i - 1])) {
            if (matchAbbrev(input[i..], locale)) |m| {
                try out.appendSlice(allocator, m.expanded);
                i += m.consumed;
                continue;
            }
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
        .{ .k = "Ms.", .v = "Miz" },
        .{ .k = "Dr.", .v = "Doctor" },
        .{ .k = "Prof.", .v = "Professor" },
        .{ .k = "Capt.", .v = "Captain" },
        .{ .k = "Cmdr.", .v = "Commander" },
        .{ .k = "Gen.", .v = "General" },
        .{ .k = "Lt.", .v = "Lieutenant" },
        .{ .k = "Sgt.", .v = "Sergeant" },
        .{ .k = "St.", .v = "Saint" },
        .{ .k = "Jr.", .v = "Junior" },
        .{ .k = "Sr.", .v = "Senior" },
        .{ .k = "Gov.", .v = "Governor" },
        .{ .k = "Dept.", .v = "Department" },
        .{ .k = "Approx.", .v = "approximately" },
        .{ .k = "approx.", .v = "approximately" },
        .{ .k = "vs.", .v = "versus" },
        .{ .k = "etc.", .v = "et cetera" },
        .{ .k = "e.g.", .v = "for example" },
        .{ .k = "i.e.", .v = "that is" },
    };
    const de_table = [_]KV{
        .{ .k = "z.B.", .v = "zum Beispiel" },
        .{ .k = "bzw.", .v = "beziehungsweise" },
        .{ .k = "usw.", .v = "und so weiter" },
        .{ .k = "ca.", .v = "zirka" },
        .{ .k = "Prof.", .v = "Professor" },
        .{ .k = "Dr.", .v = "Doktor" },
    };
    const fr_table = [_]KV{
        .{ .k = "Mme.", .v = "Madame" },
        .{ .k = "Mlle.", .v = "Mademoiselle" },
        .{ .k = "MM.", .v = "Messieurs" },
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

fn appendOrdinalEn(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64) !void {
    const ord_ones = [_][]const u8{
        "zeroth",    "first",     "second",      "third",      "fourth",
        "fifth",     "sixth",     "seventh",     "eighth",     "ninth",
        "tenth",     "eleventh",  "twelfth",     "thirteenth", "fourteenth",
        "fifteenth", "sixteenth", "seventeenth", "eighteenth", "nineteenth",
    };
    const ord_tens = [_][]const u8{ "", "", "twentieth", "thirtieth", "fortieth", "fiftieth", "sixtieth", "seventieth", "eightieth", "ninetieth" };
    const tens = [_][]const u8{ "", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety" };
    if (n < 20) {
        try out.appendSlice(allocator, ord_ones[n]);
    } else if (n < 100) {
        if (n % 10 == 0) {
            try out.appendSlice(allocator, ord_tens[n / 10]);
        } else {
            try out.appendSlice(allocator, tens[n / 10]);
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, ord_ones[n % 10]);
        }
    } else if (n < 1000) {
        try appendNumberEn(out, allocator, n / 100);
        if (n % 100 == 0) {
            try out.appendSlice(allocator, " hundredth");
        } else {
            try out.appendSlice(allocator, " hundred ");
            try appendOrdinalEn(out, allocator, n % 100);
        }
    } else if (n < 1_000_000) {
        try appendNumberEn(out, allocator, n / 1000);
        if (n % 1000 == 0) {
            try out.appendSlice(allocator, " thousandth");
        } else {
            try out.appendSlice(allocator, " thousand ");
            try appendOrdinalEn(out, allocator, n % 1000);
        }
    } else if (n < 1_000_000_000) {
        try appendNumberEn(out, allocator, n / 1_000_000);
        if (n % 1_000_000 == 0) {
            try out.appendSlice(allocator, " millionth");
        } else {
            try out.appendSlice(allocator, " million ");
            try appendOrdinalEn(out, allocator, n % 1_000_000);
        }
    } else {
        try appendNumberEn(out, allocator, n);
        try out.appendSlice(allocator, "th");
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
    } else if (n < 1_000_000_000) {
        try appendNumberEn(out, allocator, n / 1_000_000);
        try out.appendSlice(allocator, " million");
        if (n % 1_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, n % 1_000_000);
        }
    } else {
        try appendNumberEn(out, allocator, n / 1_000_000_000);
        try out.appendSlice(allocator, " billion");
        if (n % 1_000_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, n % 1_000_000_000);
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
        if (n / 1000 == 1) {
            try out.appendSlice(allocator, "ein");
        } else {
            try appendNumberDe(out, allocator, n / 1000);
        }
        try out.appendSlice(allocator, "tausend");
        if (n % 1000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberDe(out, allocator, n % 1000);
        }
    } else if (n < 1_000_000_000) {
        const mil = n / 1_000_000;
        if (mil == 1) {
            try out.appendSlice(allocator, "eine Million");
        } else {
            try appendNumberDe(out, allocator, mil);
            try out.appendSlice(allocator, " Millionen");
        }
        if (n % 1_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberDe(out, allocator, n % 1_000_000);
        }
    } else if (n < 1_000_000_000_000) {
        const mrd = n / 1_000_000_000;
        if (mrd == 1) {
            try out.appendSlice(allocator, "eine Milliarde");
        } else {
            try appendNumberDe(out, allocator, mrd);
            try out.appendSlice(allocator, " Milliarden");
        }
        if (n % 1_000_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberDe(out, allocator, n % 1_000_000_000);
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
        if (n == 71) {
            try out.appendSlice(allocator, "soixante et onze");
        } else {
            try out.appendSlice(allocator, "soixante ");
            try out.appendSlice(allocator, ones[10 + (n % 10)]);
        }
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
        if (n % 100 == 0 and n / 100 > 1) {
            try out.append(allocator, 's');
        } else if (n % 100 != 0) {
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, n % 100);
        }
    } else if (n < 1_000_000) {
        if (n / 1000 > 1) {
            try appendNumberFr(out, allocator, n / 1000);
            try out.append(allocator, ' ');
        }
        try out.appendSlice(allocator, "mille");
        if (n % 1000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, n % 1000);
        }
    } else if (n < 1_000_000_000) {
        const mil = n / 1_000_000;
        try appendNumberFr(out, allocator, mil);
        try out.appendSlice(allocator, if (mil == 1) " million" else " millions");
        if (n % 1_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, n % 1_000_000);
        }
    } else if (n < 1_000_000_000_000) {
        const mrd = n / 1_000_000_000;
        try appendNumberFr(out, allocator, mrd);
        try out.appendSlice(allocator, if (mrd == 1) " milliard" else " milliards");
        if (n % 1_000_000_000 != 0) {
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, n % 1_000_000_000);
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
            var has_q = (text[i] == '?');
            var has_ex = (text[i] == '!');
            if (is_end_punct) {
                // Consume consecutive end punctuation (`...`, `?!`, `!!!`) and trailing closing quotes/parens
                while (i + 1 < text.len and (text[i + 1] == '.' or text[i + 1] == '!' or text[i + 1] == '?')) {
                    i += 1;
                    if (text[i] == '?') has_q = true;
                    if (text[i] == '!') has_ex = true;
                }
                while (i + 1 < text.len and (text[i + 1] == '"' or text[i + 1] == '\'' or text[i + 1] == ')' or text[i + 1] == ']')) {
                    i += 1;
                }
            }
            const end_pos = if (is_end_punct or is_mid_punct) i + 1 else i;
            const trimmed = std.mem.trim(u8, text[start..end_pos], " \t\r\n");
            if (trimmed.len > 0) {
                const inton: Intonation = if (has_q) .interrogative else if (has_ex) .exclamative else if (is_end_punct) .declarative else .continuation;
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

test "normalizeText expands numbers, ordinals, currency, times, decimals, and Roman numerals in EN/DE/FR" {
    const a = std.testing.allocator;
    const en = try normalizeText(a, "Settlers III reaches 120%! 1st legion has $50.25 at 9:05, ratio 3.14, 1,250 gold.", .en);
    defer a.free(en);
    try std.testing.expectEqualStrings("Settlers three reaches one hundred twenty percent! first legion has fifty dollars and twenty five cents at nine oh five, ratio three point one four, one thousand two hundred fifty gold.", en);

    const de = try normalizeText(a, "88 Goldbarren", .de);
    defer a.free(de);
    try std.testing.expectEqualStrings("achtundachtzig Goldbarren", de);

    const fr = try normalizeText(a, "15 tâches", .fr);
    defer a.free(fr);
    try std.testing.expectEqualStrings("quinze tâches", fr);

    const w7 = try normalizeText(a, "Capt. Marcus marched 20km in 1998 — -5°C and 24kHz!", .en);
    defer a.free(w7);
    try std.testing.expect(std.mem.indexOf(u8, w7, "Captain Marcus") != null);
    try std.testing.expect(std.mem.indexOf(u8, w7, "twenty kilometers") != null);
    try std.testing.expect(std.mem.indexOf(u8, w7, "nineteen ninety eight") != null);
    try std.testing.expect(std.mem.indexOf(u8, w7, "minus five degrees Celsius") != null);
    try std.testing.expect(std.mem.indexOf(u8, w7, "twenty four kilohertz") != null);

    // Billions, >1000 ordinals, fractions, FR/DE large numbers, localized currency, and abbrev word boundary
    const big_en = try normalizeText(a, "2000000000 gold, 1001st scout, 3/4 full, -16dB.", .en);
    defer a.free(big_en);
    try std.testing.expect(std.mem.indexOf(u8, big_en, "two billion") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_en, "one thousand first") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_en, "three quarters") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_en, "minus sixteen decibels") != null);

    const big_fr = try normalizeText(a, "COM. 2000 hommes et €12,50!", .fr);
    defer a.free(big_fr);
    try std.testing.expect(std.mem.startsWith(u8, big_fr, "COM."));
    try std.testing.expect(std.mem.indexOf(u8, big_fr, "deux mille hommes") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_fr, "douze euros et cinquante centimes") != null);

    const big_de = try normalizeText(a, "1000000 Siedler, 25km, €5,20", .de);
    defer a.free(big_de);
    try std.testing.expect(std.mem.indexOf(u8, big_de, "eine Million") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_de, "fünfundzwanzig Kilometer") != null);
    try std.testing.expect(std.mem.indexOf(u8, big_de, "fünf Euro und zwanzig Cent") != null);

    const clauses = try splitClauses(a, "Wait... what?! Really!!!", 200);
    defer {
        for (clauses) |c| a.free(c.text);
        a.free(clauses);
    }
    try std.testing.expectEqual(@as(usize, 3), clauses.len);
    try std.testing.expectEqualStrings("Wait...", clauses[0].text);
    try std.testing.expectEqual(Intonation.interrogative, clauses[1].intonation);
    try std.testing.expectEqual(Intonation.exclamative, clauses[2].intonation);

    // ISO dates, #N numbers, 12-hour AM/PM times, multipliers, and km/h
    const ext = try normalizeText(a, "Squad #4 departs 2026-12-29 at 9:05 AM doing 60km/h with 3x speed!", .en);
    defer a.free(ext);
    try std.testing.expect(std.mem.indexOf(u8, ext, "number four") != null);
    try std.testing.expect(std.mem.indexOf(u8, ext, "December twenty ninth, twenty twenty six") != null);
    try std.testing.expect(std.mem.indexOf(u8, ext, "nine oh five A M") != null);
    try std.testing.expect(std.mem.indexOf(u8, ext, "sixty kilometers per hour") != null);
    try std.testing.expect(std.mem.indexOf(u8, ext, "three times") != null);

    // Semver and number ranges
    const vr = try normalizeText(a, "Release v0.17.1 supports 3-15 seconds!", .en);
    defer a.free(vr);
    try std.testing.expect(std.mem.indexOf(u8, vr, "version zero point seventeen point one") != null);
    try std.testing.expect(std.mem.indexOf(u8, vr, "three to fifteen") != null);
}

fn appendIsoDate(out: *std.ArrayList(u8), allocator: std.mem.Allocator, year: u64, month: u64, day: u64, locale: Locale) !void {
    const months_en = [_][]const u8{ "", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December" };
    const months_de = [_][]const u8{ "", "Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember" };
    const months_fr = [_][]const u8{ "", "janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre" };
    switch (locale) {
        .en => {
            try out.appendSlice(allocator, months_en[month]);
            try out.append(allocator, ' ');
            try appendOrdinalEn(out, allocator, day);
            try out.appendSlice(allocator, ", ");
            try appendYearEn(out, allocator, year);
        },
        .de => {
            try appendNumberDe(out, allocator, day);
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, months_de[month]);
            try out.append(allocator, ' ');
            try appendNumberDe(out, allocator, year);
        },
        .fr => {
            try appendNumberFr(out, allocator, day);
            try out.append(allocator, ' ');
            try out.appendSlice(allocator, months_fr[month]);
            try out.append(allocator, ' ');
            try appendNumberFr(out, allocator, year);
        },
    }
}

fn matchFraction(num: u64, denom: u64, locale: Locale) ?[]const u8 {
    if (num == 1 and denom == 2) return switch (locale) {
        .en => "one half",
        .de => "ein halb",
        .fr => "un demi",
    };
    if (num == 1 and denom == 3) return switch (locale) {
        .en => "one third",
        .de => "ein Drittel",
        .fr => "un tiers",
    };
    if (num == 2 and denom == 3) return switch (locale) {
        .en => "two thirds",
        .de => "zwei Drittel",
        .fr => "deux tiers",
    };
    if (num == 1 and denom == 4) return switch (locale) {
        .en => "one quarter",
        .de => "ein Viertel",
        .fr => "un quart",
    };
    if (num == 3 and denom == 4) return switch (locale) {
        .en => "three quarters",
        .de => "drei Viertel",
        .fr => "trois quarts",
    };
    return null;
}

fn appendYearEn(out: *std.ArrayList(u8), allocator: std.mem.Allocator, year: u64) !void {
    if (year >= 2000 and year <= 2009) {
        try out.appendSlice(allocator, "two thousand");
        if (year > 2000) {
            try out.append(allocator, ' ');
            try appendNumberEn(out, allocator, year - 2000);
        }
        return;
    }
    const hi = year / 100;
    const lo = year % 100;
    try appendNumberEn(out, allocator, hi);
    if (lo == 0) {
        try out.appendSlice(allocator, " hundred");
    } else if (lo < 10) {
        try out.appendSlice(allocator, " oh ");
        try appendNumberEn(out, allocator, lo);
    } else {
        try out.append(allocator, ' ');
        try appendNumberEn(out, allocator, lo);
    }
}

fn matchUnitSuffix(s: []const u8, singular: bool, locale: Locale) ?AbbrevMatch {
    const UnitKV = struct { k: []const u8, sing: []const u8, plur: []const u8 };
    const en_units = [_]UnitKV{
        .{ .k = "GHz", .sing = "gigahertz", .plur = "gigahertz" },
        .{ .k = "MHz", .sing = "megahertz", .plur = "megahertz" },
        .{ .k = "kHz", .sing = "kilohertz", .plur = "kilohertz" },
        .{ .k = "Hz", .sing = "hertz", .plur = "hertz" },
        .{ .k = "mph", .sing = "mile per hour", .plur = "miles per hour" },
        .{ .k = "km/h", .sing = "kilometer per hour", .plur = "kilometers per hour" },
        .{ .k = "km", .sing = "kilometer", .plur = "kilometers" },
        .{ .k = "cm", .sing = "centimeter", .plur = "centimeters" },
        .{ .k = "mm", .sing = "millimeter", .plur = "millimeters" },
        .{ .k = "kg", .sing = "kilogram", .plur = "kilograms" },
        .{ .k = "mg", .sing = "milligram", .plur = "milligrams" },
        .{ .k = "ml", .sing = "milliliter", .plur = "milliliters" },
        .{ .k = "ms", .sing = "millisecond", .plur = "milliseconds" },
        .{ .k = "dB", .sing = "decibel", .plur = "decibels" },
        .{ .k = "KB", .sing = "kilobyte", .plur = "kilobytes" },
        .{ .k = "MB", .sing = "megabyte", .plur = "megabytes" },
        .{ .k = "GB", .sing = "gigabyte", .plur = "gigabytes" },
        .{ .k = "TB", .sing = "terabyte", .plur = "terabytes" },
        .{ .k = "\xc2\xb0C", .sing = "degree Celsius", .plur = "degrees Celsius" },
        .{ .k = "\xc2\xb0F", .sing = "degree Fahrenheit", .plur = "degrees Fahrenheit" },
    };
    const de_units = [_]UnitKV{
        .{ .k = "kHz", .sing = "Kilohertz", .plur = "Kilohertz" },
        .{ .k = "Hz", .sing = "Hertz", .plur = "Hertz" },
        .{ .k = "km/h", .sing = "Kilometer pro Stunde", .plur = "Kilometer pro Stunde" },
        .{ .k = "km", .sing = "Kilometer", .plur = "Kilometer" },
        .{ .k = "kg", .sing = "Kilogramm", .plur = "Kilogramm" },
        .{ .k = "ms", .sing = "Millisekunde", .plur = "Millisekunden" },
        .{ .k = "dB", .sing = "Dezibel", .plur = "Dezibel" },
        .{ .k = "MB", .sing = "Megabyte", .plur = "Megabyte" },
        .{ .k = "GB", .sing = "Gigabyte", .plur = "Gigabyte" },
        .{ .k = "\xc2\xb0C", .sing = "Grad Celsius", .plur = "Grad Celsius" },
    };
    const fr_units = [_]UnitKV{
        .{ .k = "kHz", .sing = "kilohertz", .plur = "kilohertz" },
        .{ .k = "Hz", .sing = "hertz", .plur = "hertz" },
        .{ .k = "km/h", .sing = "kilomètre par heure", .plur = "kilomètres par heure" },
        .{ .k = "km", .sing = "kilomètre", .plur = "kilomètres" },
        .{ .k = "kg", .sing = "kilogramme", .plur = "kilogrammes" },
        .{ .k = "ms", .sing = "milliseconde", .plur = "millisecondes" },
        .{ .k = "dB", .sing = "décibel", .plur = "décibels" },
        .{ .k = "MB", .sing = "mégaoctet", .plur = "mégaoctets" },
        .{ .k = "GB", .sing = "gigaoctet", .plur = "gigaoctets" },
        .{ .k = "\xc2\xb0C", .sing = "degré Celsius", .plur = "degrés Celsius" },
    };
    const units: []const UnitKV = switch (locale) {
        .en => &en_units,
        .de => &de_units,
        .fr => &fr_units,
    };
    for (units) |u| {
        if (std.mem.startsWith(u8, s, u.k)) {
            if (s.len == u.k.len or !std.ascii.isAlphabetic(s[u.k.len])) {
                return .{ .consumed = u.k.len, .expanded = if (singular) u.sing else u.plur };
            }
        }
    }
    return null;
}

fn appendOrdinalFr(out: *std.ArrayList(u8), allocator: std.mem.Allocator, n: u64) !void {
    const special: ?[]const u8 = switch (n) {
        2 => "deuxième",
        3 => "troisième",
        4 => "quatrième",
        5 => "cinquième",
        6 => "sixième",
        7 => "septième",
        8 => "huitième",
        9 => "neuvième",
        10 => "dixième",
        else => null,
    };
    if (special) |sp| {
        try out.appendSlice(allocator, sp);
        return;
    }
    var tmp: std.ArrayList(u8) = .empty;
    defer tmp.deinit(allocator);
    try appendNumberFr(&tmp, allocator, n);
    if (tmp.items.len > 0 and tmp.items[tmp.items.len - 1] == 'e') {
        try out.appendSlice(allocator, tmp.items[0 .. tmp.items.len - 1]);
    } else {
        try out.appendSlice(allocator, tmp.items);
    }
    try out.appendSlice(allocator, "ième");
}

fn isCommonTld(tld: []const u8) bool {
    const tlds = [_][]const u8{
        "com", "org", "net", "dev", "io", "ai", "app", "gov", "edu", "co", "de", "fr", "uk", "eu", "gg", "sh", "me", "tv",
    };
    for (tlds) |t| {
        if (std.ascii.eqlIgnoreCase(tld, t)) return true;
    }
    return false;
}

test "normalizeText handles currency scales, DE/FR times, math symbols, emails, and URLs" {
    const a = std.testing.allocator;
    const s1 = try normalizeText(a, "Budget is $1.5M and €2K.", .en);
    defer a.free(s1);
    try std.testing.expect(std.mem.indexOf(u8, s1, "one point five million dollars") != null);
    try std.testing.expect(std.mem.indexOf(u8, s1, "two thousand euros") != null);

    const s2 = try normalizeText(a, "Treffen um 14:30 oder 9:00.", .de);
    defer a.free(s2);
    try std.testing.expect(std.mem.indexOf(u8, s2, "vierzehn Uhr dreißig") != null);
    try std.testing.expect(std.mem.indexOf(u8, s2, "neun Uhr") != null);

    const s3 = try normalizeText(a, "Rendez-vous à 9:00.", .fr);
    defer a.free(s3);
    try std.testing.expect(std.mem.indexOf(u8, s3, "neuf heures") != null);

    const s4 = try normalizeText(a, "Email team@zig-tts.dev or visit https://example.org (±2×3).", .en);
    defer a.free(s4);
    try std.testing.expect(std.mem.indexOf(u8, s4, "team at zig-tts dot dev") != null);
    try std.testing.expect(std.mem.indexOf(u8, s4, "example dot org") != null);
    try std.testing.expect(std.mem.indexOf(u8, s4, "plus or minus") != null);
    try std.testing.expect(std.mem.indexOf(u8, s4, "times") != null);

    const s5 = try normalizeText(a, "Rate is 3.5% over 2.5km at 98.6°F.", .en);
    defer a.free(s5);
    try std.testing.expect(std.mem.indexOf(u8, s5, "three point five percent") != null);
    try std.testing.expect(std.mem.indexOf(u8, s5, "two point five kilometers") != null);
    try std.testing.expect(std.mem.indexOf(u8, s5, "degrees Fahrenheit") != null);

    const s6 = try normalizeText(a, "Temperatur 12,5°C und 3,5%.", .de);
    defer a.free(s6);
    try std.testing.expect(std.mem.indexOf(u8, s6, "zwölf Komma fünf Grad Celsius") != null);
    try std.testing.expect(std.mem.indexOf(u8, s6, "drei Komma fünf Prozent") != null);

    const s7 = try normalizeText(a, "Le 1er et le 3e régiment.", .fr);
    defer a.free(s7);
    try std.testing.expect(std.mem.indexOf(u8, s7, "premier") != null);
    try std.testing.expect(std.mem.indexOf(u8, s7, "troisième") != null);

    // DE/FR billions, >1M EN ordinals, and quoted clause splitting
    const b_de = try normalizeText(a, "2000000000 Sterne", .de);
    defer a.free(b_de);
    try std.testing.expect(std.mem.indexOf(u8, b_de, "zwei Milliarden") != null);
    const b_fr = try normalizeText(a, "1000000000 étoiles", .fr);
    defer a.free(b_fr);
    try std.testing.expect(std.mem.indexOf(u8, b_fr, "un milliard") != null);
    const ord_m = try normalizeText(a, "1000001st visitor", .en);
    defer a.free(ord_m);
    try std.testing.expect(std.mem.indexOf(u8, ord_m, "one million first") != null);
    const q_clauses = try splitClauses(a, "He shouted \"Charge!\" Then we marched.", 200);
    defer {
        for (q_clauses) |c| a.free(c.text);
        a.free(q_clauses);
    }
    try std.testing.expectEqual(@as(usize, 2), q_clauses.len);
    try std.testing.expectEqualStrings("He shouted \"Charge!\"", q_clauses[0].text);
    try std.testing.expectEqualStrings("Then we marched.", q_clauses[1].text);
}
