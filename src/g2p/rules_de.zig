//! Pure-Zig German orthographic-to-IPA rules (`de_DE`):
//! Handles umlauts (`ä/ö/ü`), `ß`, `sch`, onset `st`/`sp`, palatal vs. velar `ch` (`/ç/` vs `/x/`),
//! diphthongs (`ei/ai/eu/äu/au/ie`), `tz/ck/pf/qu`, and word-final obstruent devoicing.
const std = @import("std");

pub fn wordToIpa(allocator: std.mem.Allocator, word: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    // Determine unstressed German prefix length so primary stress lands on the root syllable
    const stress_pos: usize = blk: {
        const prefixes = [_][]const u8{ "ver", "zer", "ent", "emp", "be", "ge", "er" };
        for (prefixes) |p| {
            if (word.len >= p.len + 3 and std.mem.startsWith(u8, word, p)) break :blk p.len;
        }
        break :blk 0;
    };
    // Count vowel groups so primary stress only marks multi-syllable words (exclude ß = 0xC3 0x9F)
    var v_groups: usize = 0;
    var prev_v = false;
    var vi: usize = 0;
    while (vi < word.len) {
        var is_v = false;
        if (word[vi] == 0xC3 and vi + 1 < word.len) {
            const b = word[vi + 1];
            // ä/ö/ü/Ä/Ö/Ü (not ß = 0x9F)
            is_v = (b == 0xA4 or b == 0xB6 or b == 0xBC or b == 0x84 or b == 0x96 or b == 0x9C);
            vi += 2;
        } else {
            const c = word[vi];
            is_v = (c == 'a' or c == 'e' or c == 'i' or c == 'o' or c == 'u' or c == 'y');
            vi += 1;
        }
        if (is_v and !prev_v) v_groups += 1;
        prev_v = is_v;
    }
    const should_stress = (v_groups >= 2);

    var i: usize = 0;
    var stressed = false;
    while (i < word.len) {
        if (should_stress and !stressed and i >= stress_pos) {
            try out.appendSlice(allocator, "ˈ");
            stressed = true;
        }
        const rem = word[i..];

        // Suffixes & foreign loan endings
        if (std.mem.eql(u8, rem, "tion")) {
            try out.appendSlice(allocator, "tsi̯oːn");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "heit")) {
            try out.appendSlice(allocator, "haɪt");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "keit")) {
            try out.appendSlice(allocator, "kaɪt");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "lich") and i > 0) {
            try out.appendSlice(allocator, "lɪç");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "isch") and i > 0) {
            try out.appendSlice(allocator, "ɪʃ");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "ung") and i > 0) {
            try out.appendSlice(allocator, "ʊŋ");
            i += 3;
            continue;
        }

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

        // Diminutive -chen is always palatal /çən/ even after back vowels (`frauchen`, `kuchen` excluded by length/stem? wait: `mädchen`, `brötchen`, `häuschen`)
        if (std.mem.eql(u8, rem, "chen") and i >= 2) {
            try out.appendSlice(allocator, "çən");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "tsch")) {
            try out.appendSlice(allocator, "tʃ");
            i += 4;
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
        if (std.mem.startsWith(u8, rem, "aa")) {
            try out.appendSlice(allocator, "aː");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ee")) {
            try out.appendSlice(allocator, "eː");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "oo")) {
            try out.appendSlice(allocator, "oː");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ph")) {
            try out.appendSlice(allocator, "f");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "th") or std.mem.startsWith(u8, rem, "dt")) {
            try out.appendSlice(allocator, "t");
            i += 2;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ss")) {
            try out.appendSlice(allocator, "s");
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
        if (std.mem.startsWith(u8, rem, "nk")) {
            try out.appendSlice(allocator, "ŋk");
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
        if ((i == 0 or (stress_pos > 0 and i == stress_pos)) and std.mem.startsWith(u8, rem, "st")) {
            try out.appendSlice(allocator, "ʃt");
            i += 2;
            continue;
        }
        if ((i == 0 or (stress_pos > 0 and i == stress_pos)) and std.mem.startsWith(u8, rem, "sp")) {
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
        if (std.mem.eql(u8, rem, "en") and i > 1) {
            try out.appendSlice(allocator, "ən");
            i += 2;
            continue;
        }
        if (std.mem.eql(u8, rem, "el") and i > 1) {
            try out.appendSlice(allocator, "əl");
            i += 2;
            continue;
        }

        const c = word[i];
        const is_end = (i + 1 == word.len);
        const next: u8 = if (!is_end) word[i + 1] else 0;
        const coda_devoice = is_end or (i + 2 == word.len and (next == 't' or next == 's'));
        switch (c) {
            'a' => try out.appendSlice(allocator, "a"),
            'e' => try out.appendSlice(allocator, if (is_end) "ə" else "ɛ"),
            'i' => try out.appendSlice(allocator, "ɪ"),
            'o' => try out.appendSlice(allocator, "ɔ"),
            'u' => try out.appendSlice(allocator, "ʊ"),
            'b' => try out.appendSlice(allocator, if (coda_devoice) "p" else "b"),
            'c' => try out.appendSlice(allocator, "k"),
            'd' => try out.appendSlice(allocator, if (coda_devoice) "t" else "d"),
            'f' => try out.appendSlice(allocator, "f"),
            'g' => try out.appendSlice(allocator, if (coda_devoice) "k" else "ɡ"),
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
                const before_vowel = (next == 'a' or next == 'e' or next == 'i' or next == 'o' or next == 'u' or next >= 0x80);
                const after_vowel = (i > 0 and (word[i - 1] == 'a' or word[i - 1] == 'e' or word[i - 1] == 'i' or word[i - 1] == 'o' or word[i - 1] == 'u' or word[i - 1] >= 0x80));
                try out.appendSlice(allocator, if ((i == 0 or after_vowel) and before_vowel) "z" else "s");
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

    const w2 = try wordToIpa(a, "verstehen");
    defer a.free(w2);
    try std.testing.expect(std.mem.indexOf(u8, w2, "ˈʃt") != null);

    const w3 = try wordToIpa(a, "rose");
    defer a.free(w3);
    try std.testing.expect(std.mem.indexOf(u8, w3, "z") != null);

    const w4 = try wordToIpa(a, "dank");
    defer a.free(w4);
    try std.testing.expectEqualStrings("daŋk", w4);

    const w5 = try wordToIpa(a, "tragen");
    defer a.free(w5);
    try std.testing.expect(std.mem.endsWith(u8, w5, "ən"));

    const w6 = try wordToIpa(a, "sagt");
    defer a.free(w6);
    try std.testing.expectEqualStrings("zakt", w6);

    const w7 = try wordToIpa(a, "mädchen");
    defer a.free(w7);
    try std.testing.expect(std.mem.endsWith(u8, w7, "çən"));
}
