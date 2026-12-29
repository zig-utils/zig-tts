//! IPA-to-Acoustic 5-Formant target table (`F1..F5`, bandwidths `B1..B5`, voicing `av`,
//! frication `af`, aspiration `ah`, nasal zero, and intrinsic duration in ms) covering
//! English, German, and French IPA symbols.
const std = @import("std");

pub const PhonemeTarget = struct {
    f: [5]f32, // Formant frequencies F1..F5 (Hz) for standard adult male tract (scaled by formant_shift)
    b: [5]f32, // Bandwidths B1..B5 (Hz)
    av: f32, // Voicing amplitude (0..1)
    af: f32, // Frication noise amplitude (0..1)
    ah: f32, // Aspiration noise amplitude (0..1)
    fric_hz: f32, // Primary frication band center (Hz)
    fric_bw: f32, // Primary frication bandwidth (Hz)
    dur_ms: f32, // Intrinsic duration (ms)
    is_vowel: bool = false,
    is_stop: bool = false,
    is_nasal: bool = false,
};

pub const silence_target = PhonemeTarget{
    .f = .{ 500, 1500, 2500, 3500, 4500 },
    .b = .{ 80, 100, 130, 200, 250 },
    .av = 0.0,
    .af = 0.0,
    .ah = 0.0,
    .fric_hz = 3000,
    .fric_bw = 1000,
    .dur_ms = 55,
};

pub fn targetForCodepoint(cp: u21) ?PhonemeTarget {
    return switch (cp) {
        // Vowels
        'i' => .{ .f = .{ 280, 2250, 2900, 3500, 4500 }, .b = .{ 55, 90, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 95, .is_vowel = true },
        'ɪ', 'ᵻ' => .{ .f = .{ 400, 1950, 2550, 3500, 4500 }, .b = .{ 60, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 75, .is_vowel = true },
        'e' => .{ .f = .{ 420, 2050, 2650, 3500, 4500 }, .b = .{ 60, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 90, .is_vowel = true },
        'ɛ' => .{ .f = .{ 550, 1800, 2500, 3500, 4500 }, .b = .{ 65, 100, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 85, .is_vowel = true },
        'æ' => .{ .f = .{ 690, 1660, 2450, 3500, 4500 }, .b = .{ 70, 105, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 100, .is_vowel = true },
        'a', 'ɑ', 'ɒ' => .{ .f = .{ 730, 1120, 2440, 3450, 4450 }, .b = .{ 75, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 100, .is_vowel = true },
        'ɔ' => .{ .f = .{ 570, 860, 2400, 3400, 4400 }, .b = .{ 70, 90, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 95, .is_vowel = true },
        'o' => .{ .f = .{ 450, 820, 2400, 3350, 4350 }, .b = .{ 65, 85, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 95, .is_vowel = true },
        'ʊ' => .{ .f = .{ 440, 1020, 2250, 3350, 4350 }, .b = .{ 65, 90, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 80, .is_vowel = true },
        'u' => .{ .f = .{ 310, 860, 2250, 3300, 4300 }, .b = .{ 60, 85, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 95, .is_vowel = true },
        'ʌ', 'ɐ' => .{ .f = .{ 620, 1220, 2450, 3500, 4500 }, .b = .{ 70, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 80, .is_vowel = true },
        'ə', 'ᵊ' => .{ .f = .{ 500, 1450, 2480, 3500, 4500 }, .b = .{ 70, 100, 140, 220, 260 }, .av = 0.92, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 62, .is_vowel = true },
        'ɜ', 'ɚ' => .{ .f = .{ 490, 1350, 1700, 3400, 4400 }, .b = .{ 70, 100, 130, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 95, .is_vowel = true },
        'y' => .{ .f = .{ 290, 1850, 2250, 3400, 4400 }, .b = .{ 55, 90, 130, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 90, .is_vowel = true },
        'ʏ' => .{ .f = .{ 350, 1680, 2200, 3400, 4400 }, .b = .{ 60, 95, 135, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 75, .is_vowel = true },
        'ɨ' => .{ .f = .{ 330, 1500, 2400, 3450, 4450 }, .b = .{ 60, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 78, .is_vowel = true },
        'ø', 'œ', 'ɶ' => .{ .f = .{ 440, 1520, 2300, 3400, 4400 }, .b = .{ 65, 95, 135, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 90, .is_vowel = true },
        'ɵ', 'ɘ' => .{ .f = .{ 430, 1380, 2380, 3450, 4450 }, .b = .{ 65, 95, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 80, .is_vowel = true },
        'ʉ', 'ɯ', 'ɤ' => .{ .f = .{ 330, 1250, 2250, 3350, 4350 }, .b = .{ 60, 90, 140, 220, 260 }, .av = 1.0, .af = 0, .ah = 0.02, .fric_hz = 3000, .fric_bw = 800, .dur_ms = 85, .is_vowel = true },

        // Nasals
        'm', 'ɱ' => .{ .f = .{ 270, 1100, 2200, 3300, 4300 }, .b = .{ 70, 120, 180, 240, 280 }, .av = 0.72, .af = 0, .ah = 0, .fric_hz = 2000, .fric_bw = 800, .dur_ms = 68, .is_nasal = true },
        'n', 'ɳ' => .{ .f = .{ 270, 1450, 2450, 3400, 4400 }, .b = .{ 70, 120, 180, 240, 280 }, .av = 0.72, .af = 0, .ah = 0, .fric_hz = 2400, .fric_bw = 800, .dur_ms = 65, .is_nasal = true },
        'ŋ', 'ɲ', 'ɴ' => .{ .f = .{ 270, 1900, 2600, 3500, 4500 }, .b = .{ 75, 130, 180, 240, 280 }, .av = 0.72, .af = 0, .ah = 0, .fric_hz = 2600, .fric_bw = 800, .dur_ms = 72, .is_nasal = true },

        // Liquids & Glides
        'l', 'ʎ', 'ɺ' => .{ .f = .{ 360, 1050, 2550, 3500, 4500 }, .b = .{ 65, 110, 160, 220, 260 }, .av = 0.85, .af = 0, .ah = 0, .fric_hz = 2500, .fric_bw = 800, .dur_ms = 68 },
        'ɫ' => .{ .f = .{ 410, 860, 2500, 3450, 4450 }, .b = .{ 70, 115, 165, 220, 260 }, .av = 0.85, .af = 0, .ah = 0, .fric_hz = 2300, .fric_bw = 800, .dur_ms = 72 },
        'ɹ', 'r', 'ɾ', 'ʁ', 'ɽ' => .{ .f = .{ 380, 1300, 1680, 3300, 4300 }, .b = .{ 70, 110, 140, 220, 260 }, .av = 0.85, .af = 0.05, .ah = 0, .fric_hz = 1800, .fric_bw = 700, .dur_ms = 65 },
        'w', 'ʋ' => .{ .f = .{ 300, 680, 2250, 3300, 4300 }, .b = .{ 60, 90, 150, 220, 260 }, .av = 0.88, .af = 0, .ah = 0, .fric_hz = 1600, .fric_bw = 700, .dur_ms = 65 },
        'ɥ' => .{ .f = .{ 290, 1750, 2200, 3400, 4400 }, .b = .{ 60, 95, 150, 220, 260 }, .av = 0.88, .af = 0, .ah = 0, .fric_hz = 2600, .fric_bw = 800, .dur_ms = 60 },
        'j' => .{ .f = .{ 280, 2200, 2950, 3550, 4550 }, .b = .{ 60, 95, 150, 220, 260 }, .av = 0.88, .af = 0, .ah = 0, .fric_hz = 3200, .fric_bw = 800, .dur_ms = 62 },

        // Voiceless Fricatives
        's' => .{ .f = .{ 320, 1500, 2600, 3600, 4600 }, .b = .{ 120, 180, 250, 300, 350 }, .av = 0.0, .af = 0.85, .ah = 0.05, .fric_hz = 6200, .fric_bw = 1800, .dur_ms = 85 },
        'ʃ', 'ɕ' => .{ .f = .{ 320, 1800, 2500, 3500, 4500 }, .b = .{ 120, 180, 250, 300, 350 }, .av = 0.0, .af = 0.85, .ah = 0.05, .fric_hz = 2900, .fric_bw = 1200, .dur_ms = 90 },
        'f', 'ɸ' => .{ .f = .{ 350, 1300, 2300, 3400, 4400 }, .b = .{ 120, 180, 250, 300, 350 }, .av = 0.0, .af = 0.55, .ah = 0.1, .fric_hz = 4200, .fric_bw = 2600, .dur_ms = 80 },
        'θ' => .{ .f = .{ 350, 1450, 2500, 3500, 4500 }, .b = .{ 120, 180, 250, 300, 350 }, .av = 0.0, .af = 0.45, .ah = 0.1, .fric_hz = 4800, .fric_bw = 2800, .dur_ms = 75 },
        'ç', 'x', 'χ', 'ħ' => .{ .f = .{ 350, 1900, 2600, 3500, 4500 }, .b = .{ 120, 180, 250, 300, 350 }, .av = 0.0, .af = 0.70, .ah = 0.15, .fric_hz = 3200, .fric_bw = 1600, .dur_ms = 80 },
        'h', 'ɦ' => .{ .f = .{ 500, 1500, 2500, 3500, 4500 }, .b = .{ 100, 140, 200, 260, 300 }, .av = 0.0, .af = 0.15, .ah = 0.65, .fric_hz = 2200, .fric_bw = 1800, .dur_ms = 65 },

        // Voiced Fricatives
        'z' => .{ .f = .{ 300, 1500, 2600, 3600, 4600 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.52, .af = 0.62, .ah = 0, .fric_hz = 5800, .fric_bw = 1800, .dur_ms = 75 },
        'ʒ', 'ʑ' => .{ .f = .{ 300, 1800, 2500, 3500, 4500 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.55, .af = 0.58, .ah = 0, .fric_hz = 2800, .fric_bw = 1200, .dur_ms = 78 },
        'v', 'β' => .{ .f = .{ 320, 1250, 2300, 3400, 4400 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.58, .af = 0.40, .ah = 0, .fric_hz = 3800, .fric_bw = 2200, .dur_ms = 70 },
        'ð', 'ɣ', 'ʕ' => .{ .f = .{ 320, 1450, 2500, 3500, 4500 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.58, .af = 0.32, .ah = 0, .fric_hz = 4400, .fric_bw = 2400, .dur_ms = 65 },

        // Stops & Affricates
        'p' => .{ .f = .{ 300, 900, 2100, 3300, 4300 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.0, .af = 0.65, .ah = 0.35, .fric_hz = 1600, .fric_bw = 1400, .dur_ms = 68, .is_stop = true },
        't', 'ʈ' => .{ .f = .{ 300, 1650, 2600, 3500, 4500 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.0, .af = 0.78, .ah = 0.35, .fric_hz = 4200, .fric_bw = 1800, .dur_ms = 66, .is_stop = true },
        'k', 'c', 'q' => .{ .f = .{ 300, 1850, 2300, 3400, 4400 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.0, .af = 0.75, .ah = 0.35, .fric_hz = 2400, .fric_bw = 1200, .dur_ms = 70, .is_stop = true },
        'b' => .{ .f = .{ 250, 900, 2100, 3300, 4300 }, .b = .{ 90, 140, 210, 270, 310 }, .av = 0.45, .af = 0.35, .ah = 0.05, .fric_hz = 1400, .fric_bw = 1200, .dur_ms = 60, .is_stop = true },
        'd', 'ɖ' => .{ .f = .{ 250, 1650, 2600, 3500, 4500 }, .b = .{ 90, 140, 210, 270, 310 }, .av = 0.45, .af = 0.42, .ah = 0.05, .fric_hz = 3800, .fric_bw = 1600, .dur_ms = 58, .is_stop = true },
        'ɡ', 'g', 'ɟ', 'ɢ' => .{ .f = .{ 250, 1850, 2300, 3400, 4400 }, .b = .{ 90, 140, 210, 270, 310 }, .av = 0.45, .af = 0.40, .ah = 0.05, .fric_hz = 2200, .fric_bw = 1100, .dur_ms = 62, .is_stop = true },
        'ʧ' => .{ .f = .{ 300, 1800, 2550, 3500, 4500 }, .b = .{ 110, 160, 230, 290, 330 }, .av = 0.0, .af = 0.85, .ah = 0.15, .fric_hz = 3200, .fric_bw = 1300, .dur_ms = 92, .is_stop = true },
        'ʤ' => .{ .f = .{ 280, 1800, 2550, 3500, 4500 }, .b = .{ 100, 150, 220, 280, 320 }, .av = 0.48, .af = 0.65, .ah = 0.05, .fric_hz = 3000, .fric_bw = 1300, .dur_ms = 86, .is_stop = true },
        'ʦ' => .{ .f = .{ 310, 1600, 2600, 3550, 4550 }, .b = .{ 110, 165, 240, 295, 340 }, .av = 0.0, .af = 0.88, .ah = 0.10, .fric_hz = 5600, .fric_bw = 1700, .dur_ms = 88, .is_stop = true },
        'ʣ' => .{ .f = .{ 280, 1580, 2580, 3550, 4550 }, .b = .{ 100, 155, 225, 285, 325 }, .av = 0.50, .af = 0.62, .ah = 0.04, .fric_hz = 5200, .fric_bw = 1700, .dur_ms = 82, .is_stop = true },
        'ʔ' => .{ .f = silence_target.f, .b = silence_target.b, .av = 0.0, .af = 0.0, .ah = 0.05, .fric_hz = 2000, .fric_bw = 1000, .dur_ms = 34, .is_stop = true },

        // Punctuation / word boundaries
        ' ' => .{ .f = silence_target.f, .b = silence_target.b, .av = 0, .af = 0, .ah = 0, .fric_hz = 3000, .fric_bw = 1000, .dur_ms = 32 },
        ',' => .{ .f = silence_target.f, .b = silence_target.b, .av = 0, .af = 0, .ah = 0, .fric_hz = 3000, .fric_bw = 1000, .dur_ms = 140 },
        ';', ':', '—' => .{ .f = silence_target.f, .b = silence_target.b, .av = 0, .af = 0, .ah = 0, .fric_hz = 3000, .fric_bw = 1000, .dur_ms = 180 },
        '.', '!', '?', '…' => .{ .f = silence_target.f, .b = silence_target.b, .av = 0, .af = 0, .ah = 0, .fric_hz = 3000, .fric_bw = 1000, .dur_ms = 240 },
        else => null,
    };
}
