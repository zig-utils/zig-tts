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

    // Add primary stress mark on multi-syllable words
    var vowel_groups: usize = 0;
    var prev_v = false;
    for (word) |c| {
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
                try out.appendSlice(allocator, if (i == 0 and word.len <= 4) "ð" else "θ");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "ph")) {
                try out.appendSlice(allocator, "f");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "wh")) {
                try out.appendSlice(allocator, "w");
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
            if (std.mem.eql(u8, d, "ee") or std.mem.eql(u8, d, "ea")) {
                try out.appendSlice(allocator, "iː");
                i += 2;
                continue;
            }
            if (std.mem.eql(u8, d, "oo")) {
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
            's' => try out.appendSlice(allocator, if (i == word.len - 1 and i > 0 and isVowel(word[i - 1])) "z" else "s"),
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
}
