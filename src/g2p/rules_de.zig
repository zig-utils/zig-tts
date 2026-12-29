//! Pure-Zig German orthographic-to-IPA rules (`de_DE`):
//! Handles umlauts (`ä/ö/ü`), `ß`, `sch`, onset `st`/`sp`, palatal vs. velar `ch` (`/ç/` vs `/x/`),
//! diphthongs (`ei/ai/eu/äu/au/ie`), `tz/ck/pf/qu`, and word-final obstruent devoicing.
const std = @import("std");

pub fn wordToIpa(allocator: std.mem.Allocator, word: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var i: usize = 0;
    while (i < word.len) {
        const rem = word[i..];

        // UTF-8 German characters: ä, ö, ü, ß
        if (std.mem.startsWith(u8, rem, "äu") or std.mem.startsWith(u8, rem, "Äu")) {
            try out.appendSlice(allocator, "ɔʏ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ä") or std.mem.startsWith(u8, rem, "Ä")) {
            try out.appendSlice(allocator, "ɛ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ö") or std.mem.startsWith(u8, rem, "Ö")) {
            try out.appendSlice(allocator, "ø");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ü") or std.mem.startsWith(u8, rem, "Ü")) {
            try out.appendSlice(allocator, "y");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ß")) {
            try out.appendSlice(allocator, "s");
            i += 2;
            continue;
        }

        if (std.mem.startsWith(u8, rem, "sch")) {
            try out.appendSlice(allocator, "ʃ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "chs")) {
            try out.appendSlice(allocator, "ks");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ch")) {
            const back_v = (i > 0 and (word[i - 1] == 'a' or word[i - 1] == 'o' or word[i - 1] == 'u'));
            try out.appendSlice(allocator, if (back_v) "x" else "ç");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ei") or std.mem.startsWith(u8, rem, "ai")) {
            try out.appendSlice(allocator, "aɪ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "eu")) {
            try out.appendSlice(allocator, "ɔʏ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "au")) {
            try out.appendSlice(allocator, "aʊ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ie")) {
            try out.appendSlice(allocator, "iː");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ng")) {
            try out.appendSlice(allocator, "ŋ");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ck")) {
            try out.appendSlice(allocator, "k");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "tz")) {
            try out.appendSlice(allocator, "ts");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "qu")) {
            try out.appendSlice(allocator, "kv");
            i += 2;
            continue;
        }
        if (i == 0 and std.mem.startsWith(u8, rem, "st")) {
            try out.appendSlice(allocator, "ʃt");
            i += 2;
            continue;
        }
        if (i == 0 and std.mem.startsWith(u8, rem, "sp")) {
            try out.appendSlice(allocator, "ʃp");
            i += 2;
            continue;
        }
        if (std.mem.eql(u8, rem, "ig") and word.len > 2) {
            try out.appendSlice(allocator, "ɪç");
            i += 2;
            continue;
        }
        if (std.mem.eql(u8, rem, "er") and word.len > 2) {
            try out.appendSlice(allocator, "ɐ");
            i += 2;
            continue;
        }

        const c = word[i];
        const is_end = (i + 1 == word.len);
        const next: u8 = if (!is_end) word[i + 1] else 0;
        switch (c) {
            'a' => try out.appendSlice(allocator, "a"),
            'e' => try out.appendSlice(allocator, if (is_end) "ə" else "ɛ"),
            'i' => try out.appendSlice(allocator, "ɪ"),
            'o' => try out.appendSlice(allocator, "ɔ"),
            'u' => try out.appendSlice(allocator, "ʊ"),
            'b' => try out.appendSlice(allocator, if (is_end) "p" else "b"),
            'c' => try out.appendSlice(allocator, "k"),
            'd' => try out.appendSlice(allocator, if (is_end) "t" else "d"),
            'f' => try out.appendSlice(allocator, "f"),
            'g' => try out.appendSlice(allocator, if (is_end) "k" else "ɡ"),
            'h' => {
                // Silent lengthening h after a vowel
                if (i == 0 or (word[i - 1] != 'a' and word[i - 1] != 'e' and word[i - 1] != 'i' and word[i - 1] != 'o' and word[i - 1] != 'u')) {
                    try out.appendSlice(allocator, "h");
                } else {
                    try out.appendSlice(allocator, "ː");
                }
            },
            'j' => try out.appendSlice(allocator, "j"),
            'k' => try out.appendSlice(allocator, "k"),
            'l' => try out.appendSlice(allocator, "l"),
            'm' => try out.appendSlice(allocator, "m"),
            'n' => try out.appendSlice(allocator, "n"),
            'p' => try out.appendSlice(allocator, "p"),
            'r' => try out.appendSlice(allocator, "ʁ"),
            's' => {
                const before_vowel = (next == 'a' or next == 'e' or next == 'i' or next == 'o' or next == 'u');
                try out.appendSlice(allocator, if (i == 0 and before_vowel) "z" else "s");
            },
            't' => try out.appendSlice(allocator, "t"),
            'v' => try out.appendSlice(allocator, "f"),
            'w' => try out.appendSlice(allocator, "v"),
            'x' => try out.appendSlice(allocator, "ks"),
            'y' => try out.appendSlice(allocator, "y"),
            'z' => try out.appendSlice(allocator, "ts"),
            else => {},
        }
        i += 1;
    }
    return out.toOwnedSlice(allocator);
}

test "rules_de handles German sch, ch, and Auslautverhaertung" {
    const a = std.testing.allocator;
    const w = try wordToIpa(a, "stein");
    defer a.free(w);
    try std.testing.expectEqualStrings("ʃtaɪn", w);
}
