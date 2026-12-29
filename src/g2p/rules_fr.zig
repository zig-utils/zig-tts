//! Pure-Zig French orthographic-to-IPA rules (`fr_FR`):
//! Handles nasal vowels (`an/en/in/on/un`), vowel digraphs (`ou/au/eau/oi/ai/eu`),
//! accented vowels (`é/è/ê/à/ù/ô/î/ç`), `ch/gn/qu/ph`, and silent final consonants.
const std = @import("std");

inline fn isAsciiVowel(c: u8) bool {
    return c == 'a' or c == 'e' or c == 'i' or c == 'o' or c == 'u' or c == 'y';
}

pub fn wordToIpa(allocator: std.mem.Allocator, word: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < word.len) {
        const rem = word[i..];

        // Accented UTF-8 French letters (lowercase and uppercase)
        if (std.mem.startsWith(u8, rem, "é") or std.mem.startsWith(u8, rem, "É")) {
            try out.appendSlice(allocator, "e");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "è") or std.mem.startsWith(u8, rem, "ê") or std.mem.startsWith(u8, rem, "ë") or
            std.mem.startsWith(u8, rem, "È") or std.mem.startsWith(u8, rem, "Ê") or std.mem.startsWith(u8, rem, "Ë"))
        {
            try out.appendSlice(allocator, "ɛ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "à") or std.mem.startsWith(u8, rem, "â") or
            std.mem.startsWith(u8, rem, "À") or std.mem.startsWith(u8, rem, "Â"))
        {
            try out.appendSlice(allocator, "a");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ô") or std.mem.startsWith(u8, rem, "Ô")) {
            try out.appendSlice(allocator, "o");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ù") or std.mem.startsWith(u8, rem, "û") or
            std.mem.startsWith(u8, rem, "Ù") or std.mem.startsWith(u8, rem, "Û"))
        {
            try out.appendSlice(allocator, "y");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "î") or std.mem.startsWith(u8, rem, "ï") or
            std.mem.startsWith(u8, rem, "Î") or std.mem.startsWith(u8, rem, "Ï"))
        {
            try out.appendSlice(allocator, "i");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ç") or std.mem.startsWith(u8, rem, "Ç")) {
            try out.appendSlice(allocator, "s");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "œu") or std.mem.startsWith(u8, rem, "Œu")) {
            try out.appendSlice(allocator, "œ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "œ") or std.mem.startsWith(u8, rem, "Œ")) {
            try out.appendSlice(allocator, "œ");
            i += 2;
            continue;
        }

        // Common French suffixes (`-euse` -> /øz/, `-eur` -> /œʁ/, `ex` + vowel -> /ɛɡz/)
        if (std.mem.eql(u8, rem, "euse") and i > 0) {
            try out.appendSlice(allocator, "øz");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "eur") and i > 0) {
            try out.appendSlice(allocator, "œʁ");
            i += 3;
            continue;
        }
        if (i == 0 and std.mem.startsWith(u8, rem, "ex") and rem.len >= 3 and (isAsciiVowel(rem[2]) or rem[2] == 'h')) {
            try out.appendSlice(allocator, "ɛɡz");
            i += 2;
            continue;
        }

        if (std.mem.startsWith(u8, rem, "eau")) {
            try out.appendSlice(allocator, "o");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ain") or std.mem.startsWith(u8, rem, "ein")) {
            const after = if (i + 3 < word.len) word[i + 3] else 0;
            if (!isAsciiVowel(after)) {
                try out.appendSlice(allocator, "ɛ\u{0303}");
                i += 3;
                continue;
            }
        }
        if (std.mem.startsWith(u8, rem, "tion")) {
            try out.appendSlice(allocator, "sjɔ\u{0303}");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ill") and i > 0) {
            try out.appendSlice(allocator, "j");
            i += 3;
            continue;
        }

        if (rem.len >= 2) {
            const d = rem[0..2];
            const after: u8 = if (i + 2 < word.len) word[i + 2] else 0;
            const not_followed_by_vowel_or_nasal = (!isAsciiVowel(after) and after != 'n' and after != 'm');

            if (std.mem.eql(u8, d, "ch")) {
                // ch before r/l (chronique, chrétien) -> /k/, otherwise /ʃ/
                try out.appendSlice(allocator, if (after == 'r' or after == 'l') "k" else "ʃ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "gu") and (after == 'e' or after == 'i' or after == 'y')) {
                try out.appendSlice(allocator, "ɡ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ge") and (after == 'a' or after == 'o')) {
                try out.appendSlice(allocator, "ʒ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ss")) {
                try out.appendSlice(allocator, "s");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "cc") and (after == 'e' or after == 'i' or after == 'y')) {
                try out.appendSlice(allocator, "ks");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oy")) {
                try out.appendSlice(allocator, "waj");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "gn")) {
                try out.appendSlice(allocator, "ɲ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ph")) {
                try out.appendSlice(allocator, "f");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "qu")) {
                try out.appendSlice(allocator, "k");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ou")) {
                try out.appendSlice(allocator, "u");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "au")) {
                try out.appendSlice(allocator, "o");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oi")) {
                try out.appendSlice(allocator, "wa");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ui")) {
                try out.appendSlice(allocator, "ɥi");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ai") or std.mem.eql(u8, d, "ei")) {
                try out.appendSlice(allocator, "ɛ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "eu")) {
                try out.appendSlice(allocator, "ø");
                i += 2;
                continue;
            }
            if ((std.mem.eql(u8, d, "an") or std.mem.eql(u8, d, "am") or std.mem.eql(u8, d, "en") or std.mem.eql(u8, d, "em")) and not_followed_by_vowel_or_nasal) {
                try out.appendSlice(allocator, "ɑ\u{0303}");
                i += 2;
                continue;
            }
            if ((std.mem.eql(u8, d, "on") or std.mem.eql(u8, d, "om")) and not_followed_by_vowel_or_nasal) {
                try out.appendSlice(allocator, "ɔ\u{0303}");
                i += 2;
                continue;
            }
            if ((std.mem.eql(u8, d, "in") or std.mem.eql(u8, d, "im") or std.mem.eql(u8, d, "yn") or std.mem.eql(u8, d, "ym")) and not_followed_by_vowel_or_nasal) {
                try out.appendSlice(allocator, "ɛ\u{0303}");
                i += 2;
                continue;
            }
            if ((std.mem.eql(u8, d, "un") or std.mem.eql(u8, d, "um")) and not_followed_by_vowel_or_nasal) {
                try out.appendSlice(allocator, "œ\u{0303}");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "er") and i + 2 == word.len and word.len > 3) {
                try out.appendSlice(allocator, "e");
                i += 2;
                continue;
            }
            // Collapse geminate consonants (`ll`, `tt`, `rr`, `mm`, `nn`, `pp`, `cc`, `ff`, `bb`, `dd`)
            if (d[0] == d[1] and !isAsciiVowel(d[0]) and d[0] != 's') {
                i += 1;
                continue;
            }
        }

        const c = word[i];
        const is_end = (i + 1 == word.len);
        const next: u8 = if (!is_end) word[i + 1] else 0;

        // Silent final consonants (s, t, d, p, x, z) and silent final e
        if (is_end and word.len > 2 and (c == 'e' or c == 's' or c == 't' or c == 'd' or c == 'p' or c == 'x' or c == 'z')) {
            i += 1;
            continue;
        }

        const next_soft_e = (next == 'e' or next == 'i' or next == 'y' or
            (i + 2 < word.len and word[i + 1] == 0xC3 and (word[i + 2] == 0xA9 or word[i + 2] == 0xA8 or word[i + 2] == 0xAA or word[i + 2] == 0xAB or word[i + 2] == 0xAE or word[i + 2] == 0xAF)));
        // French open 'e' before doubled consonant or coda consonant cluster (`elle`, `ette`, `esse`, `erre`, `lettre`)
        const open_e = (c == 'e' and i + 2 < word.len and !isAsciiVowel(word[i + 1]) and !isAsciiVowel(word[i + 2]) and word[i + 1] < 0x80 and word[i + 2] < 0x80);
        switch (c) {
            'a' => try out.appendSlice(allocator, "a"),
            'e' => try out.appendSlice(allocator, if (open_e) "ɛ" else "ə"),
            'i', 'y' => try out.appendSlice(allocator, "i"),
            'o' => try out.appendSlice(allocator, "ɔ"),
            'u' => try out.appendSlice(allocator, "y"),
            'b' => try out.appendSlice(allocator, "b"),
            'c' => try out.appendSlice(allocator, if (next_soft_e) "s" else "k"),
            'd' => try out.appendSlice(allocator, "d"),
            'f' => try out.appendSlice(allocator, "f"),
            'g' => try out.appendSlice(allocator, if (next_soft_e) "ʒ" else "ɡ"),
            'h' => {},
            'j' => try out.appendSlice(allocator, "ʒ"),
            'k', 'q' => try out.appendSlice(allocator, "k"),
            'l' => try out.appendSlice(allocator, "l"),
            'm' => try out.appendSlice(allocator, "m"),
            'n' => try out.appendSlice(allocator, "n"),
            'p' => try out.appendSlice(allocator, "p"),
            'r' => try out.appendSlice(allocator, "ʁ"),
            's' => {
                const prev_v = (i > 0 and (isAsciiVowel(word[i - 1]) or word[i - 1] >= 0x80));
                const next_v = (isAsciiVowel(next) or next >= 0x80);
                try out.appendSlice(allocator, if (prev_v and next_v) "z" else "s");
            },
            't' => try out.appendSlice(allocator, "t"),
            'v' => try out.appendSlice(allocator, "v"),
            'w' => try out.appendSlice(allocator, "w"),
            'x' => try out.appendSlice(allocator, "ks"),
            'z' => try out.appendSlice(allocator, "z"),
            else => {},
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

test "rules_fr converts French nasals and silent finals" {
    const a = std.testing.allocator;
    const w = try wordToIpa(a, "château");
    defer a.free(w);
    try std.testing.expectEqualStrings("ʃato", w);

    const w2 = try wordToIpa(a, "général");
    defer a.free(w2);
    try std.testing.expect(std.mem.startsWith(u8, w2, "ʒe"));

    const w3 = try wordToIpa(a, "nuit");
    defer a.free(w3);
    try std.testing.expectEqualStrings("nɥi", w3);

    const w4 = try wordToIpa(a, "belle");
    defer a.free(w4);
    try std.testing.expectEqualStrings("bɛl", w4);

    const w5 = try wordToIpa(a, "terre");
    defer a.free(w5);
    try std.testing.expectEqualStrings("tɛʁ", w5);

    const w6 = try wordToIpa(a, "chanteur");
    defer a.free(w6);
    try std.testing.expect(std.mem.endsWith(u8, w6, "œʁ"));

    const w7 = try wordToIpa(a, "exemple");
    defer a.free(w7);
    try std.testing.expect(std.mem.startsWith(u8, w7, "ɛɡz"));
}
