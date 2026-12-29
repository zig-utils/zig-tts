//! Pure-Zig English contextual letter-to-sound (LTS) rules with morphological suffix handling
//! and primary stress assignment for out-of-vocabulary words.
const std = @import("std");

inline fn isVowel(c: u8) bool {
    return c == 'a' or c == 'e' or c == 'i' or c == 'o' or c == 'u' or c == 'y';
}

/// Convert an ASCII-lowercased English word to IPA using contextual digraph/trigraph rules.
pub fn wordToIpa(allocator: std.mem.Allocator, word: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (word.len == 0) return out.toOwnedSlice(allocator);

    // Add primary stress mark on multi-syllable words (excluding silent final 'e' unless syllabic -le)
    const count_end: usize = if (word.len > 2 and word[word.len - 1] == 'e' and !isVowel(word[word.len - 2]) and word[word.len - 2] != 'l')
        word.len - 1
    else
        word.len;
    var vowel_groups: usize = 0;
    var prev_v = false;
    for (word[0..count_end]) |c| {
        const v = isVowel(c);
        if (v and !prev_v) vowel_groups += 1;
        prev_v = v;
    }
    if (vowel_groups >= 2) try out.appendSlice(allocator, "ˈ");

    var i: usize = 0;
    while (i < word.len) {
        const rem = word[i..];

        // Multi-letter suffixes & clusters
        if (std.mem.startsWith(u8, rem, "tion")) {
            try out.appendSlice(allocator, "ʃən");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "sion")) {
            try out.appendSlice(allocator, "ʒən");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ture") and i + 4 == word.len) {
            try out.appendSlice(allocator, "tʃəɹ");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "sure") and i + 4 == word.len and i > 0) {
            try out.appendSlice(allocator, "ʒəɹ");
            i += 4;
            continue;
        }
        if ((std.mem.startsWith(u8, rem, "cial") or std.mem.startsWith(u8, rem, "tial")) and i + 4 == word.len) {
            try out.appendSlice(allocator, "ʃəl");
            i += 4;
            continue;
        }
        if ((std.mem.startsWith(u8, rem, "able") or std.mem.startsWith(u8, rem, "ible")) and i + 4 == word.len and word.len > 5) {
            try out.appendSlice(allocator, "əbəl");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "eigh")) {
            try out.appendSlice(allocator, "eɪ");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ough")) {
            try out.appendSlice(allocator, "oʊ");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ight")) {
            try out.appendSlice(allocator, "aɪt");
            i += 4;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "igh")) {
            try out.appendSlice(allocator, "aɪ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "alk") and (i + 3 == word.len or !isVowel(word[i + 3]))) {
            try out.appendSlice(allocator, "ɔːk");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "all") and i + 3 == word.len and word.len >= 4) {
            try out.appendSlice(allocator, "ɔːl");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "age") and i + 3 == word.len and word.len > 4) {
            try out.appendSlice(allocator, "ɪdʒ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "tch")) {
            try out.appendSlice(allocator, "tʃ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "dge")) {
            try out.appendSlice(allocator, "dʒ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "sch")) {
            try out.appendSlice(allocator, "sk");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ear") and (i + 3 == word.len or !isVowel(word[i + 3]))) {
            try out.appendSlice(allocator, "ɪɹ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "air") or (std.mem.startsWith(u8, rem, "are") and i + 3 == word.len and word.len > 3)) {
            try out.appendSlice(allocator, "ɛɹ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ore") and i + 3 == word.len) {
            try out.appendSlice(allocator, "ɔːɹ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ing") and i + 3 == word.len) {
            try out.appendSlice(allocator, "ɪŋ");
            i += 3;
            continue;
        }
        if (std.mem.startsWith(u8, rem, "ous") and i + 3 == word.len) {
            try out.appendSlice(allocator, "əs");
            i += 3;
            continue;
        }
        // Silent 't' in -stle / -sten (`castle`, `whistle`, `listen`, `fasten`)
        if (std.mem.eql(u8, rem, "stle") and i > 0) {
            try out.appendSlice(allocator, "səl");
            i += 4;
            continue;
        }
        if (std.mem.eql(u8, rem, "sten") and i > 0) {
            try out.appendSlice(allocator, "sən");
            i += 4;
            continue;
        }
        // Final -ed past tense voicing (`wanted`/`added` -> /ɪd/, `walked`/`washed` -> /t/, `played` -> /d/)
        if (std.mem.eql(u8, rem, "ed") and i >= 2) {
            const prev = word[i - 1];
            if (prev == 't' or prev == 'd') {
                try out.appendSlice(allocator, "ɪd");
            } else if (prev == 'p' or prev == 'k' or prev == 'f' or prev == 's' or prev == 'x' or
                (i >= 2 and (std.mem.eql(u8, word[i - 2 .. i], "sh") or std.mem.eql(u8, word[i - 2 .. i], "ch"))))
            {
                try out.appendSlice(allocator, "t");
            } else {
                try out.appendSlice(allocator, "d");
            }
            i += 2;
            continue;
        }
        // Final -es after sibilants (`boxes`, `watches`, `ashes`, `passes`, `judges` -> /ɪz/)
        if (std.mem.eql(u8, rem, "es") and i >= 2) {
            const prev = word[i - 1];
            if (prev == 's' or prev == 'x' or prev == 'z' or
                (i >= 2 and (std.mem.eql(u8, word[i - 2 .. i], "sh") or std.mem.eql(u8, word[i - 2 .. i], "ch"))))
            {
                try out.appendSlice(allocator, "ɪz");
                i += 2;
                continue;
            }
        }
        // Final syllabic -le after stop/fricative (e.g. "noble", "temple", "castle", "fiddle")
        if (rem.len == 3 and rem[1] == 'l' and rem[2] == 'e' and !isVowel(rem[0]) and i > 0) {
            const c0 = rem[0];
            if (c0 == 'b' or c0 == 'p' or c0 == 't' or c0 == 'd' or c0 == 'g' or c0 == 'k' or c0 == 'c' or c0 == 'f' or c0 == 'z') {
                const cons: []const u8 = switch (c0) {
                    'b' => "b",
                    'p' => "p",
                    't' => "t",
                    'd' => "d",
                    'g' => "ɡ",
                    'k', 'c' => "k",
                    'f' => "f",
                    'z' => "z",
                    else => "",
                };
                try out.appendSlice(allocator, cons);
                try out.appendSlice(allocator, "əl");
                i += 3;
                continue;
            }
        }

        // Digraphs
        if (rem.len >= 2) {
            const d = rem[0..2];
            if (std.mem.eql(u8, d, "sh")) {
                try out.appendSlice(allocator, "ʃ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ch")) {
                try out.appendSlice(allocator, "tʃ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "th")) {
                try out.appendSlice(allocator, "θ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ph")) {
                try out.appendSlice(allocator, "f");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "gh")) {
                // Word-initial gh -> /g/ (ghost), otherwise silent
                if (i == 0) try out.appendSlice(allocator, "ɡ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "wh")) {
                if (i + 2 < word.len and word[i + 2] == 'o') {
                    try out.appendSlice(allocator, "h");
                } else {
                    try out.appendSlice(allocator, "w");
                }
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "mb") and i + 2 == word.len) {
                try out.appendSlice(allocator, "m");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "bt") and i + 2 == word.len) {
                try out.appendSlice(allocator, "t");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ng")) {
                try out.appendSlice(allocator, "ŋ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ck")) {
                try out.appendSlice(allocator, "k");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "qu")) {
                try out.appendSlice(allocator, "kw");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "kn") and i == 0) {
                try out.appendSlice(allocator, "n");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "wr") and i == 0) {
                try out.appendSlice(allocator, "ɹ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "gn") and (i == 0 or i + 2 == word.len)) {
                try out.appendSlice(allocator, "n");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ps") and i == 0) {
                try out.appendSlice(allocator, "s");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "sc") and i + 2 < word.len and (word[i + 2] == 'e' or word[i + 2] == 'i' or word[i + 2] == 'y')) {
                try out.appendSlice(allocator, "s");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "cc") and i + 2 < word.len and (word[i + 2] == 'e' or word[i + 2] == 'i' or word[i + 2] == 'y')) {
                try out.appendSlice(allocator, "ks");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "wa") and i + 2 < word.len and word[i + 2] != 'y' and word[i + 2] != 'i' and word[i + 2] != 'k' and word[i + 2] != 'g') {
                // `water`, `watch`, `warm`, `want`, `wander` -> /wɑː/ (or /wɔː/ before r)
                try out.appendSlice(allocator, if (word[i + 2] == 'r') "wɔː" else "wɑː");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ti") and i > 0 and i + 2 < word.len and (word[i + 2] == 'a' or word[i + 2] == 'e' or word[i + 2] == 'o')) {
                try out.appendSlice(allocator, "ʃ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ey") and i + 2 == word.len) {
                try out.appendSlice(allocator, "i");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ee") or std.mem.eql(u8, d, "ea") or std.mem.eql(u8, d, "ie")) {
                try out.appendSlice(allocator, "iː");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oo") or std.mem.eql(u8, d, "ew") or (std.mem.eql(u8, d, "ue") and i + 2 == word.len)) {
                try out.appendSlice(allocator, "uː");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ai") or std.mem.eql(u8, d, "ay")) {
                try out.appendSlice(allocator, "eɪ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oa") or std.mem.eql(u8, d, "ow")) {
                try out.appendSlice(allocator, "oʊ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ou")) {
                try out.appendSlice(allocator, "aʊ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oi") or std.mem.eql(u8, d, "oy")) {
                try out.appendSlice(allocator, "ɔɪ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "au") or std.mem.eql(u8, d, "aw")) {
                try out.appendSlice(allocator, "ɔː");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "er") or std.mem.eql(u8, d, "ir") or std.mem.eql(u8, d, "ur")) {
                try out.appendSlice(allocator, "ɜːɹ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ar")) {
                try out.appendSlice(allocator, "ɑːɹ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "or")) {
                try out.appendSlice(allocator, "ɔːɹ");
                i += 2;
                continue;
            }
            // Skip geminate consonants (`ll`, `tt`, `ss`, `pp`, `mm`, `nn`)
            if (d[0] == d[1] and !isVowel(d[0])) {
                i += 1;
                continue;
            }
        }

        const c = word[i];
        const next: u8 = if (i + 1 < word.len) word[i + 1] else 0;
        const has_silent_e = (i + 2 < word.len and !isVowel(next) and word[i + 2] == 'e' and i + 3 == word.len);

        switch (c) {
            'a' => try out.appendSlice(allocator, if (has_silent_e) "eɪ" else "æ"),
            'e' => {
                if (i == word.len - 1 and word.len > 2) {
                    // Silent final e
                } else {
                    try out.appendSlice(allocator, if (has_silent_e) "iː" else "ɛ");
                }
            },
            'i' => try out.appendSlice(allocator, if (has_silent_e) "aɪ" else "ɪ"),
            'o' => try out.appendSlice(allocator, if (has_silent_e) "oʊ" else "ɑː"),
            'u' => try out.appendSlice(allocator, if (has_silent_e) "juː" else "ʌ"),
            'y' => try out.appendSlice(allocator, if (i == 0) "j" else if (i == word.len - 1) "i" else "ɪ"),
            'b' => try out.appendSlice(allocator, "b"),
            'c' => try out.appendSlice(allocator, if (next == 'e' or next == 'i' or next == 'y') "s" else "k"),
            'd' => try out.appendSlice(allocator, "d"),
            'f' => try out.appendSlice(allocator, "f"),
            'g' => try out.appendSlice(allocator, if (next == 'e' or next == 'i' or next == 'y') "dʒ" else "ɡ"),
            'h' => try out.appendSlice(allocator, "h"),
            'j' => try out.appendSlice(allocator, "dʒ"),
            'k' => try out.appendSlice(allocator, "k"),
            'l' => try out.appendSlice(allocator, "l"),
            'm' => try out.appendSlice(allocator, "m"),
            'n' => try out.appendSlice(allocator, "n"),
            'p' => try out.appendSlice(allocator, "p"),
            'q' => try out.appendSlice(allocator, "k"),
            'r' => try out.appendSlice(allocator, "ɹ"),
            's' => {
                const voiced_prev = (i > 0 and (isVowel(word[i - 1]) or word[i - 1] == 'b' or word[i - 1] == 'd' or word[i - 1] == 'g' or word[i - 1] == 'l' or word[i - 1] == 'm' or word[i - 1] == 'n' or word[i - 1] == 'r' or word[i - 1] == 'v'));
                try out.appendSlice(allocator, if (i == word.len - 1 and voiced_prev) "z" else "s");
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

test "rules_en converts common English patterns" {
    const a = std.testing.allocator;
    const w = try wordToIpa(a, "knight");
    defer a.free(w);
    try std.testing.expectEqualStrings("naɪt", w);

    const w2 = try wordToIpa(a, "stalk");
    defer a.free(w2);
    try std.testing.expectEqualStrings("stɔːk", w2);

    const w3 = try wordToIpa(a, "gnome");
    defer a.free(w3);
    try std.testing.expectEqualStrings("noʊm", w3);

    const w4 = try wordToIpa(a, "scene");
    defer a.free(w4);
    try std.testing.expectEqualStrings("siːn", w4);

    const w5 = try wordToIpa(a, "sleigh");
    defer a.free(w5);
    try std.testing.expectEqualStrings("sleɪ", w5);

    const w6 = try wordToIpa(a, "walked");
    defer a.free(w6);
    try std.testing.expect(std.mem.endsWith(u8, w6, "kt"));

    const w7 = try wordToIpa(a, "listen");
    defer a.free(w7);
    try std.testing.expect(std.mem.endsWith(u8, w7, "sən"));

    const w8 = try wordToIpa(a, "accent");
    defer a.free(w8);
    try std.testing.expect(std.mem.indexOf(u8, w8, "ks") != null);
}
