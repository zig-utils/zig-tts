//! Canonical IPA symbol tables for Kokoro-82M (exact 178-entry Misaki/Kokoro vocabulary),
//! Piper/VITS phoneme ID maps, and internal phonetic feature tags for the Formant engine.
const std = @import("std");

pub const Locale = enum {
    en,
    de,
    fr,

    pub fn parse(raw: []const u8) Locale {
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        if (trimmed.len >= 2) {
            if ((trimmed[0] == 'd' or trimmed[0] == 'D') and (trimmed[1] == 'e' or trimmed[1] == 'E')) return .de;
            if ((trimmed[0] == 'f' or trimmed[0] == 'F') and (trimmed[1] == 'r' or trimmed[1] == 'R')) return .fr;
            if (std.ascii.eqlIgnoreCase(trimmed, "german") or std.ascii.eqlIgnoreCase(trimmed, "deutsch")) return .de;
            if (std.ascii.eqlIgnoreCase(trimmed, "french") or std.ascii.eqlIgnoreCase(trimmed, "français")) return .fr;
        }
        return .en;
    }

    pub fn code(self: Locale) []const u8 {
        return switch (self) {
            .en => "en",
            .de => "de",
            .fr => "fr",
        };
    }
};

/// Official Kokoro-82M (v1.0) 178-token IPA vocabulary (pad=0, token IDs 1..177).
/// Exact match to `hexgrad/Kokoro-82M` `config.json` `vocab` mapping.
pub const kokoro_vocab_size: usize = 178;

pub const KokoroEntry = struct {
    cp: u21,
    id: u16,
};

pub const kokoro_table = [_]KokoroEntry{
    .{ .cp = ';', .id = 1 },
    .{ .cp = ':', .id = 2 },
    .{ .cp = ',', .id = 3 },
    .{ .cp = '.', .id = 4 },
    .{ .cp = '!', .id = 5 },
    .{ .cp = '?', .id = 6 },
    .{ .cp = '—', .id = 9 },
    .{ .cp = '…', .id = 10 },
    .{ .cp = '"', .id = 11 },
    .{ .cp = '(', .id = 12 },
    .{ .cp = ')', .id = 13 },
    .{ .cp = '“', .id = 14 },
    .{ .cp = '”', .id = 15 },
    .{ .cp = ' ', .id = 16 },
    .{ .cp = '\u{0303}', .id = 17 }, // combining tilde (nasal)
    .{ .cp = 'ʣ', .id = 18 },
    .{ .cp = 'ʥ', .id = 19 },
    .{ .cp = 'ʦ', .id = 20 },
    .{ .cp = 'ʨ', .id = 21 },
    .{ .cp = 'ᵝ', .id = 22 },
    .{ .cp = '\u{AB67}', .id = 23 },
    .{ .cp = 'A', .id = 24 },
    .{ .cp = 'I', .id = 25 },
    .{ .cp = 'O', .id = 31 },
    .{ .cp = 'Q', .id = 33 },
    .{ .cp = 'S', .id = 35 },
    .{ .cp = 'T', .id = 36 },
    .{ .cp = 'W', .id = 39 },
    .{ .cp = 'Y', .id = 41 },
    .{ .cp = 'ᵊ', .id = 42 },
    .{ .cp = 'a', .id = 43 },
    .{ .cp = 'b', .id = 44 },
    .{ .cp = 'c', .id = 45 },
    .{ .cp = 'd', .id = 46 },
    .{ .cp = 'e', .id = 47 },
    .{ .cp = 'f', .id = 48 },
    .{ .cp = 'h', .id = 50 },
    .{ .cp = 'i', .id = 51 },
    .{ .cp = 'j', .id = 52 },
    .{ .cp = 'k', .id = 53 },
    .{ .cp = 'l', .id = 54 },
    .{ .cp = 'm', .id = 55 },
    .{ .cp = 'n', .id = 56 },
    .{ .cp = 'o', .id = 57 },
    .{ .cp = 'p', .id = 58 },
    .{ .cp = 'q', .id = 59 },
    .{ .cp = 'r', .id = 60 },
    .{ .cp = 's', .id = 61 },
    .{ .cp = 't', .id = 62 },
    .{ .cp = 'u', .id = 63 },
    .{ .cp = 'v', .id = 64 },
    .{ .cp = 'w', .id = 65 },
    .{ .cp = 'x', .id = 66 },
    .{ .cp = 'y', .id = 67 },
    .{ .cp = 'z', .id = 68 },
    .{ .cp = 'ɑ', .id = 69 },
    .{ .cp = 'ɐ', .id = 70 },
    .{ .cp = 'ɒ', .id = 71 },
    .{ .cp = 'æ', .id = 72 },
    .{ .cp = 'β', .id = 75 },
    .{ .cp = 'ɔ', .id = 76 },
    .{ .cp = 'ɕ', .id = 77 },
    .{ .cp = 'ç', .id = 78 },
    .{ .cp = 'ɖ', .id = 80 },
    .{ .cp = 'ð', .id = 81 },
    .{ .cp = 'ʤ', .id = 82 },
    .{ .cp = 'ə', .id = 83 },
    .{ .cp = 'ɚ', .id = 85 },
    .{ .cp = 'ɛ', .id = 86 },
    .{ .cp = 'ɜ', .id = 87 },
    .{ .cp = 'ɟ', .id = 90 },
    .{ .cp = 'ɡ', .id = 92 },
    .{ .cp = 'g', .id = 92 }, // ASCII g alias -> IPA ɡ
    .{ .cp = 'ɥ', .id = 99 },
    .{ .cp = 'ɨ', .id = 101 },
    .{ .cp = 'ɪ', .id = 102 },
    .{ .cp = 'ʝ', .id = 103 },
    .{ .cp = 'ɯ', .id = 110 },
    .{ .cp = 'ɰ', .id = 111 },
    .{ .cp = 'ŋ', .id = 112 },
    .{ .cp = 'ɳ', .id = 113 },
    .{ .cp = 'ɲ', .id = 114 },
    .{ .cp = 'ɴ', .id = 115 },
    .{ .cp = 'ø', .id = 116 },
    .{ .cp = 'ɸ', .id = 118 },
    .{ .cp = 'θ', .id = 119 },
    .{ .cp = 'œ', .id = 120 },
    .{ .cp = 'ɹ', .id = 123 },
    .{ .cp = 'ɾ', .id = 125 },
    .{ .cp = 'ɻ', .id = 126 },
    .{ .cp = 'ʁ', .id = 128 },
    .{ .cp = 'ɽ', .id = 129 },
    .{ .cp = 'ʂ', .id = 130 },
    .{ .cp = 'ʃ', .id = 131 },
    .{ .cp = 'ʈ', .id = 132 },
    .{ .cp = 'ʧ', .id = 133 },
    .{ .cp = 'ʊ', .id = 135 },
    .{ .cp = 'ʋ', .id = 136 },
    .{ .cp = 'ʌ', .id = 138 },
    .{ .cp = 'ɣ', .id = 139 },
    .{ .cp = 'ɤ', .id = 140 },
    .{ .cp = 'χ', .id = 142 },
    .{ .cp = 'ʎ', .id = 143 },
    .{ .cp = 'ʏ', .id = 67 }, // German rounded near-close front vowel -> closest Kokoro 'y'
    .{ .cp = 'ʒ', .id = 147 },
    .{ .cp = 'ʔ', .id = 148 },
    .{ .cp = 'ˈ', .id = 156 },
    .{ .cp = 'ˌ', .id = 157 },
    .{ .cp = 'ː', .id = 158 },
    .{ .cp = 'ʰ', .id = 162 },
    .{ .cp = 'ʲ', .id = 164 },
    .{ .cp = '↓', .id = 169 },
    .{ .cp = '→', .id = 171 },
    .{ .cp = '↗', .id = 172 },
    .{ .cp = '↘', .id = 173 },
    .{ .cp = 'ᵻ', .id = 177 },
};

const ascii_kokoro_lut: [128]u16 = blk: {
    var lut: [128]u16 = @splat(0);
    for (kokoro_table) |e| {
        if (e.cp < 128) lut[@intCast(e.cp)] = e.id;
    }
    break :blk lut;
};

pub fn kokoroIdForCodepoint(cp: u21) ?u16 {
    if (cp < 128) {
        const id = ascii_kokoro_lut[@intCast(cp)];
        return if (id != 0) id else null;
    }
    for (kokoro_table) |e| {
        if (e.cp == cp) return e.id;
    }
    return null;
}

/// Encode UTF-8 IPA string into Kokoro-82M token IDs wrapped with `[0, ...ids..., 0]` (max 512 tokens).
pub fn encodeKokoroTokens(allocator: std.mem.Allocator, ipa: []const u8) ![]u16 {
    var ids: std.ArrayList(u16) = .empty;
    errdefer ids.deinit(allocator);
    try ids.append(allocator, 0);

    var i: usize = 0;
    while (i < ipa.len and ids.items.len < 511) {
        const seq_len = std.unicode.utf8ByteSequenceLength(ipa[i]) catch {
            i += 1;
            continue;
        };
        if (i + seq_len > ipa.len) break;
        const cp = std.unicode.utf8Decode(ipa[i .. i + seq_len]) catch {
            i += 1;
            continue;
        };
        i += seq_len;

        // Fold common IPA affricate pairs `tʃ` -> `ʧ` (133), `ts` -> `ʦ` (20), `dʒ` -> `ʤ` (82), `dz` -> `ʣ` (18)
        if ((cp == 't' or cp == 'd') and i < ipa.len) {
            const next_len = std.unicode.utf8ByteSequenceLength(ipa[i]) catch 0;
            if (next_len > 0 and i + next_len <= ipa.len) {
                const next_cp = std.unicode.utf8Decode(ipa[i .. i + next_len]) catch 0;
                const folded: ?u16 = if (cp == 't' and next_cp == 'ʃ')
                    133
                else if (cp == 't' and next_cp == 's')
                    20
                else if (cp == 'd' and next_cp == 'ʒ')
                    82
                else if (cp == 'd' and next_cp == 'z')
                    18
                else
                    null;
                if (folded) |fid| {
                    try ids.append(allocator, fid);
                    i += next_len;
                    continue;
                }
            }
        }

        if (kokoroIdForCodepoint(cp)) |id| {
            try ids.append(allocator, id);
        }
    }
    try ids.append(allocator, 0);
    return ids.toOwnedSlice(allocator);
}

test "encodeKokoroTokens wraps with pad 0, folds affricates, and maps German ʏ" {
    const a = std.testing.allocator;
    const ids = try encodeKokoroTokens(a, "tʃiː ˈjuː tsɔʏ");
    defer a.free(ids);
    try std.testing.expectEqual(@as(u16, 0), ids[0]);
    try std.testing.expectEqual(@as(u16, 133), ids[1]); // ʧ
    try std.testing.expectEqual(@as(u16, 51), ids[2]); // i
    try std.testing.expectEqual(@as(u16, 158), ids[3]); // ː
    try std.testing.expect(std.mem.indexOfScalar(u16, ids, 20) != null); // ʦ
    try std.testing.expect(std.mem.indexOfScalar(u16, ids, 67) != null); // ʏ -> y
    try std.testing.expectEqual(@as(u16, 0), ids[ids.len - 1]);
    try std.testing.expectEqual(Locale.de, Locale.parse("german"));
    try std.testing.expectEqual(Locale.fr, Locale.parse("fr-FR"));
}
