//! Built-in usable voice catalog:
//! - 12 general-purpose voices (`narrator`, `announcer`, `hero_male`, `hero_female`, `elder_sage`,
//!   `youth_scout`, `commander`, `scholar`, `merchant`, `villain_deep`, `ethereal_oracle`, `retro_synth`)
//! - Dedicated Settlers III character cast (5 Deities: `settlers.jupiter`, `settlers.horus`,
//!   `settlers.chih_yu`, `settlers.qnqura`, `settlers.council`; 4 Faction Heralds: `settlers.marcus`,
//!   `settlers.imhotep`, `settlers.master_shen`, `settlers.lyra`; 3 localized tactical alert voices:
//!   `settlers.alert_en`, `settlers.alert_de`, `settlers.alert_fr`)
//! Every voice includes both neural Kokoro/VITS recipes AND tuned zero-download Formant parameters.
const std = @import("std");
const voice_mod = @import("Voice.zig");
const pack = @import("pack.zig");
const blend = @import("blend.zig");

pub const Voice = voice_mod.Voice;

pub const PresetEntry = struct {
    id: [:0]const u8,
    pack_name: []const u8,
    json: []const u8,
};

pub const settlers_lexicon_json: []const u8 = @embedFile("settlers_lexicon.json");

pub const builtin_presets = [_]PresetEntry{
    // ── 12 General-Purpose Usable Default Voices ─────────────────────────────────────────────
    .{
        .id = "narrator",
        .pack_name = "default",
        .json =
        \\{"id":"narrator","name":"Narrator","description":"Warm, authoritative storyteller","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_george","weight":0.65},{"voice":"am_michael","weight":0.35}],"traits":{"age":0.25,"depth":0.35,"warmth":0.45,"rasp":0.08,"expressiveness":1.15}},
        \\ "prosody":{"speaking_rate":0.95,"pitch_semitones":-1.0,"formant_shift":0.97,"pause_scale":1.08},
        \\ "formant":{"base_f0_hz":112,"open_quotient":0.56},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":140,"gain_db":2.0,"q":0.7},{"type":"peak","freq_hz":2800,"gain_db":1.5,"q":1.2}],"reverb":{"preset":"small_room","wet":0.08,"predelay_ms":10},"loudness_lufs":-16.0},
        \\ "styles":{"welcoming":{"speaking_rate":0.95,"expressiveness":1.15},"solemn":{"speaking_rate":0.86,"pitch_semitones":-2.0,"expressiveness":0.95},"triumphant":{"speaking_rate":1.00,"pitch_semitones":0.5,"expressiveness":1.40},"whisper":{"speaking_rate":0.88,"pitch_semitones":-0.5,"expressiveness":0.80}}}
        ,
    },
    .{
        .id = "announcer",
        .pack_name = "default",
        .json =
        \\{"id":"announcer","name":"Announcer","description":"Crisp, clear UI and tactical alerts","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"af_heart","weight":0.60},{"voice":"af_bella","weight":0.40}],"traits":{"age":-0.10,"depth":-0.10,"warmth":0.20,"expressiveness":1.05}},
        \\ "prosody":{"speaking_rate":1.02,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":205,"open_quotient":0.60},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3200,"gain_db":3.0,"q":1.4}],"reverb":{"preset":"none","wet":0.0},"loudness_lufs":-14.0},
        \\ "styles":{"urgent":{"speaking_rate":1.12,"pitch_semitones":1.0,"expressiveness":1.35},"celebrating":{"speaking_rate":1.06,"pitch_semitones":0.8,"expressiveness":1.35}}}
        ,
    },
    .{
        .id = "hero_male",
        .pack_name = "default",
        .json =
        \\{"id":"hero_male","name":"Hero (Male)","description":"Grounded, confident protagonist","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_adam","weight":0.55},{"voice":"am_michael","weight":0.45}],"traits":{"depth":0.25,"warmth":0.25,"rasp":0.05,"expressiveness":1.10}},
        \\ "prosody":{"speaking_rate":1.00,"pitch_semitones":-0.5,"formant_shift":0.98},
        \\ "formant":{"base_f0_hz":124,"open_quotient":0.55},
        \\ "fx":{"loudness_lufs":-16.0},
        \\ "styles":{"commanding":{"speaking_rate":0.96,"pitch_semitones":-1.5,"expressiveness":1.25},"urgent":{"speaking_rate":1.10,"pitch_semitones":0.5,"expressiveness":1.35},"solemn":{"speaking_rate":0.88,"pitch_semitones":-1.5,"expressiveness":0.95}}}
        ,
    },
    .{
        .id = "hero_female",
        .pack_name = "default",
        .json =
        \\{"id":"hero_female","name":"Hero (Female)","description":"Clear, determined protagonist","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"af_nova","weight":0.55},{"voice":"bf_emma","weight":0.45}],"traits":{"warmth":0.30,"expressiveness":1.15}},
        \\ "prosody":{"speaking_rate":1.00,"pitch_semitones":0.0,"formant_shift":1.02},
        \\ "formant":{"base_f0_hz":215,"open_quotient":0.60},
        \\ "fx":{"loudness_lufs":-16.0},
        \\ "styles":{"commanding":{"speaking_rate":0.96,"pitch_semitones":-1.5,"expressiveness":1.25},"urgent":{"speaking_rate":1.10,"pitch_semitones":0.5,"expressiveness":1.35},"solemn":{"speaking_rate":0.88,"pitch_semitones":-1.5,"expressiveness":0.95}}}
        ,
    },
    .{
        .id = "elder_sage",
        .pack_name = "default",
        .json =
        \\{"id":"elder_sage","name":"Elder Sage","description":"Weathered, slow, wise mentor","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_lewis","weight":0.70},{"voice":"bm_george","weight":0.30}],"traits":{"age":0.80,"depth":0.40,"warmth":0.50,"rasp":0.32,"expressiveness":1.10}},
        \\ "prosody":{"speaking_rate":0.86,"pitch_semitones":-2.0,"formant_shift":0.94,"pause_scale":1.20},
        \\ "formant":{"base_f0_hz":98,"open_quotient":0.64},
        \\ "fx":{"saturation":{"mode":"tube","drive":0.12},"reverb":{"preset":"medium_room","wet":0.14,"predelay_ms":14},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "youth_scout",
        .pack_name = "default",
        .json =
        \\{"id":"youth_scout","name":"Youth Scout","description":"Energetic, bright, brisk messenger","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_puck","weight":0.60},{"voice":"af_sky","weight":0.40}],"traits":{"age":-0.65,"depth":-0.35,"warmth":0.20,"expressiveness":1.30}},
        \\ "prosody":{"speaking_rate":1.10,"pitch_semitones":2.0,"formant_shift":1.06},
        \\ "formant":{"base_f0_hz":168,"open_quotient":0.58},
        \\ "fx":{"eq":[{"type":"high_shelf","freq_hz":6000,"gain_db":2.0,"q":0.7}],"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "commander",
        .pack_name = "default",
        .json =
        \\{"id":"commander","name":"Commander","description":"Sharp, authoritative military officer","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_onyx","weight":0.75},{"voice":"am_fenrir","weight":0.25}],"traits":{"age":0.20,"depth":0.55,"warmth":-0.10,"rasp":0.20,"expressiveness":1.20}},
        \\ "prosody":{"speaking_rate":0.98,"pitch_semitones":-1.5,"formant_shift":0.95},
        \\ "formant":{"base_f0_hz":106,"open_quotient":0.50},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":2800,"gain_db":3.0,"q":1.3}],"compressor":{"threshold_db":-20,"ratio":4.0},"reverb":{"preset":"small_room","wet":0.06},"loudness_lufs":-15.0},
        \\ "styles":{"commanding":{"speaking_rate":0.94,"pitch_semitones":-2.2,"expressiveness":1.30},"urgent":{"speaking_rate":1.10,"pitch_semitones":0.0,"expressiveness":1.40},"triumphant":{"speaking_rate":1.02,"pitch_semitones":-0.5,"expressiveness":1.45}}}
        ,
    },
    .{
        .id = "scholar",
        .pack_name = "default",
        .json =
        \\{"id":"scholar","name":"Scholar","description":"Measured, articulate academic","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_daniel","weight":0.60},{"voice":"bf_isabella","weight":0.40}],"traits":{"age":0.30,"depth":0.10,"warmth":0.25,"expressiveness":0.95}},
        \\ "prosody":{"speaking_rate":0.94,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":134,"open_quotient":0.58},
        \\ "fx":{"reverb":{"preset":"small_room","wet":0.08},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "merchant",
        .pack_name = "default",
        .json =
        \\{"id":"merchant","name":"Merchant","description":"Warm, lively, expressive trader","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_fenrir","weight":0.55},{"voice":"am_echo","weight":0.45}],"traits":{"age":0.10,"depth":0.10,"warmth":0.55,"rasp":0.10,"expressiveness":1.40}},
        \\ "prosody":{"speaking_rate":1.06,"pitch_semitones":0.5,"formant_shift":1.01},
        \\ "formant":{"base_f0_hz":138,"open_quotient":0.57},
        \\ "fx":{"saturation":{"mode":"tape","drive":0.10},"reverb":{"preset":"small_room","wet":0.10},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "villain_deep",
        .pack_name = "default",
        .json =
        \\{"id":"villain_deep","name":"Deep Villain","description":"Menacing, resonant bass in a dark hall","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_onyx","weight":0.80},{"voice":"bm_lewis","weight":0.20}],"traits":{"age":0.35,"depth":0.85,"warmth":-0.25,"rasp":0.38,"expressiveness":1.25}},
        \\ "prosody":{"speaking_rate":0.88,"pitch_semitones":-3.5,"formant_shift":0.89},
        \\ "formant":{"base_f0_hz":84,"open_quotient":0.48},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":105,"gain_db":4.5,"q":0.7}],"saturation":{"mode":"tube","drive":0.22},"reverb":{"preset":"large_hall","wet":0.26,"predelay_ms":30},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "ethereal_oracle",
        .pack_name = "default",
        .json =
        \\{"id":"ethereal_oracle","name":"Ethereal Oracle","description":"Airy, mysterious, reverbed alto","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bf_alice","weight":0.65},{"voice":"af_sarah","weight":0.35}],"traits":{"age":0.10,"depth":-0.20,"warmth":0.40,"breathiness":0.45,"expressiveness":1.05}},
        \\ "prosody":{"speaking_rate":0.88,"pitch_semitones":1.0,"formant_shift":1.04},
        \\ "formant":{"base_f0_hz":228,"open_quotient":0.72},
        \\ "fx":{"eq":[{"type":"high_shelf","freq_hz":7500,"gain_db":3.0,"q":0.7}],"reverb":{"preset":"cathedral","wet":0.32,"predelay_ms":38},"divine_layer":{"enabled":true,"sub_octave_db":-26,"chorus_wet":0.14},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "retro_synth",
        .pack_name = "default",
        .json =
        \\{"id":"retro_synth","name":"Retro Synth","description":"Zero-download stylized formant voice","locale":"en","engine":"formant",
        \\ "identity":{"traits":{"rasp":0.05,"expressiveness":1.0}},
        \\ "prosody":{"speaking_rate":1.00,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":130,"open_quotient":0.55},
        \\ "fx":{"eq":[{"type":"high_pass","freq_hz":280,"q":0.7},{"type":"low_pass","freq_hz":4800,"q":0.7}],"saturation":{"mode":"tape","drive":0.15},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "whisper_rogue",
        .pack_name = "default",
        .json =
        \\{"id":"whisper_rogue","name":"Whisper Rogue","description":"Hushed, breathy stealth scout & assassin","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_echo","weight":0.60},{"voice":"bf_alice","weight":0.40}],"traits":{"age":-0.15,"depth":-0.10,"warmth":0.15,"rasp":0.25,"breathiness":0.65,"expressiveness":0.90}},
        \\ "prosody":{"speaking_rate":0.92,"pitch_semitones":-1.0,"formant_shift":1.01},
        \\ "formant":{"base_f0_hz":132,"open_quotient":0.76},
        \\ "fx":{"eq":[{"type":"high_pass","freq_hz":180,"q":0.7},{"type":"high_shelf","freq_hz":5500,"gain_db":3.5,"q":0.7}],"reverb":{"preset":"small_room","wet":0.06},"loudness_lufs":-18.0}}
        ,
    },
    .{
        .id = "battle_dwarf",
        .pack_name = "default",
        .json =
        \\{"id":"battle_dwarf","name":"Battle Dwarf","description":"Gravelly, booming mountain blacksmith & warrior","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_onyx","weight":0.55},{"voice":"bm_lewis","weight":0.45}],"traits":{"age":0.55,"depth":0.75,"warmth":0.20,"rasp":0.45,"expressiveness":1.35}},
        \\ "prosody":{"speaking_rate":0.93,"pitch_semitones":-3.0,"formant_shift":0.88},
        \\ "formant":{"base_f0_hz":88,"open_quotient":0.46},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":135,"gain_db":4.0,"q":0.7},{"type":"peak","freq_hz":2400,"gain_db":2.5,"q":1.2}],"saturation":{"mode":"tube","drive":0.28},"reverb":{"preset":"medium_room","wet":0.16},"loudness_lufs":-15.5}}
        ,
    },
    .{
        .id = "royal_herald",
        .pack_name = "default",
        .json =
        \\{"id":"royal_herald","name":"Royal Herald","description":"Crisp, theatrical court herald & tournament caller","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_george","weight":0.55},{"voice":"am_michael","weight":0.45}],"traits":{"age":0.05,"depth":0.25,"warmth":0.30,"expressiveness":1.40}},
        \\ "prosody":{"speaking_rate":1.00,"pitch_semitones":0.5,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":134,"open_quotient":0.53},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3000,"gain_db":3.0,"q":1.2}],"compressor":{"threshold_db":-18,"ratio":3.5},"reverb":{"preset":"large_hall","wet":0.18,"predelay_ms":20},"loudness_lufs":-15.0}}
        ,
    },
    .{
        .id = "sci_fi_ai",
        .pack_name = "default",
        .json =
        \\{"id":"sci_fi_ai","name":"Starship AI","description":"Calm, precise, slightly resonant ship computer","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"af_nova","weight":0.60},{"voice":"bf_isabella","weight":0.40}],"traits":{"age":0.0,"depth":-0.15,"warmth":-0.10,"expressiveness":0.65}},
        \\ "prosody":{"speaking_rate":1.02,"pitch_semitones":0.0,"formant_shift":1.03},
        \\ "formant":{"base_f0_hz":210,"open_quotient":0.58},
        \\ "fx":{"eq":[{"type":"high_pass","freq_hz":200,"q":0.7},{"type":"peak","freq_hz":4200,"gain_db":2.5,"q":1.4}],"reverb":{"preset":"plate","wet":0.14,"predelay_ms":12},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "de_narrator",
        .pack_name = "default",
        .json =
        \\{"id":"de_narrator","name":"Erzähler (DE)","description":"Warmer, ruhiger deutscher Chronist","locale":"de","engine":"vits","vits_model":"piper-de-thorsten",
        \\ "identity":{"traits":{"age":0.25,"depth":0.30,"warmth":0.45,"expressiveness":1.15}},
        \\ "prosody":{"speaking_rate":0.95,"pitch_semitones":-1.0,"formant_shift":0.97},
        \\ "formant":{"base_f0_hz":114,"open_quotient":0.56},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":150,"gain_db":2.0,"q":0.7}],"reverb":{"preset":"small_room","wet":0.08},"loudness_lufs":-16.0},
        \\ "styles":{"solemn":{"speaking_rate":0.86,"pitch_semitones":-2.0,"expressiveness":0.95},"triumphant":{"speaking_rate":1.02,"pitch_semitones":0.5,"expressiveness":1.35}}}
        ,
    },
    .{
        .id = "fr_narrator",
        .pack_name = "default",
        .json =
        \\{"id":"fr_narrator","name":"Narrateur (FR)","description":"Conteur français chaleureux et posé","locale":"fr","engine":"vits","vits_model":"piper-fr-siwis",
        \\ "identity":{"blend":[{"voice":"ff_siwis","weight":1.0}],"traits":{"age":0.15,"warmth":0.40,"expressiveness":1.15}},
        \\ "prosody":{"speaking_rate":0.96,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":198,"open_quotient":0.60},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":180,"gain_db":1.5,"q":0.7}],"reverb":{"preset":"small_room","wet":0.08},"loudness_lufs":-16.0},
        \\ "styles":{"solemn":{"speaking_rate":0.88,"pitch_semitones":-1.0,"expressiveness":0.95},"triumphant":{"speaking_rate":1.02,"pitch_semitones":0.5,"expressiveness":1.35}}}
        ,
    },

    // ── Settlers III Character Cast (5 Deities + 4 Heralds + 3 Localized Alerts) ────────────
    .{
        .id = "settlers.jupiter",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.jupiter","name":"Jupiter","description":"Booming, theatrical Olympian patron of Rome","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_george","weight":0.55},{"voice":"am_onyx","weight":0.35},{"voice":"am_fenrir","weight":0.10}],"traits":{"age":0.35,"depth":0.65,"warmth":0.30,"rasp":0.18,"expressiveness":1.30}},
        \\ "prosody":{"speaking_rate":0.92,"pitch_semitones":-2.5,"formant_shift":0.92,"pause_scale":1.15},
        \\ "formant":{"base_f0_hz":94,"open_quotient":0.52},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":120,"gain_db":3.5,"q":0.7},{"type":"peak","freq_hz":2800,"gain_db":2.0,"q":1.2}],"saturation":{"mode":"tube","drive":0.14},"reverb":{"preset":"large_hall","wet":0.22,"predelay_ms":28},"divine_layer":{"enabled":true,"sub_octave_db":-22,"chorus_wet":0.10},"loudness_lufs":-16.0},
        \\ "styles":{"triumphant":{"speaking_rate":0.96,"pitch_semitones":-1.5,"expressiveness":1.45},"commanding":{"speaking_rate":0.90,"pitch_semitones":-3.0,"expressiveness":1.25}}}
        ,
    },
    .{
        .id = "settlers.horus",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.horus","name":"Horus","description":"Regal, sunlit, unhurried lord of the Nile","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_onyx","weight":0.60},{"voice":"bm_daniel","weight":0.40}],"traits":{"age":0.30,"depth":0.60,"warmth":0.25,"rasp":0.10,"expressiveness":1.10}},
        \\ "prosody":{"speaking_rate":0.89,"pitch_semitones":-2.0,"formant_shift":0.93,"pause_scale":1.18},
        \\ "formant":{"base_f0_hz":98,"open_quotient":0.54},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":180,"gain_db":2.5,"q":0.8},{"type":"peak","freq_hz":3100,"gain_db":1.5,"q":1.2}],"reverb":{"preset":"cathedral","wet":0.25,"predelay_ms":36},"divine_layer":{"enabled":true,"sub_octave_db":-24,"chorus_wet":0.08},"loudness_lufs":-16.0},
        \\ "styles":{"commanding":{"speaking_rate":0.87,"pitch_semitones":-2.5},"triumphant":{"speaking_rate":0.94,"pitch_semitones":-1.2}}}
        ,
    },
    .{
        .id = "settlers.chih_yu",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.chih_yu","name":"Ch'ih-Yu","description":"Fierce, disciplined, stoic dragon warlord","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_fenrir","weight":0.50},{"voice":"am_onyx","weight":0.35},{"voice":"bm_lewis","weight":0.15}],"traits":{"age":0.40,"depth":0.50,"warmth":-0.15,"rasp":0.28,"expressiveness":1.15}},
        \\ "prosody":{"speaking_rate":0.95,"pitch_semitones":-1.5,"formant_shift":0.95,"pause_scale":1.08},
        \\ "formant":{"base_f0_hz":104,"open_quotient":0.49},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3400,"gain_db":3.0,"q":1.3}],"saturation":{"mode":"tube","drive":0.18},"reverb":{"preset":"medium_room","wet":0.18,"predelay_ms":18},"divine_layer":{"enabled":true,"sub_octave_db":-25,"chorus_wet":0.06},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "settlers.qnqura",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.qnqura","name":"Q'nqüra","description":"Fierce, warm, commanding highland matriarch","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bf_emma","weight":0.55},{"voice":"af_nova","weight":0.30},{"voice":"bf_isabella","weight":0.15}],"traits":{"age":0.15,"depth":0.20,"warmth":0.45,"rasp":0.06,"expressiveness":1.25}},
        \\ "prosody":{"speaking_rate":0.94,"pitch_semitones":-1.0,"formant_shift":0.98,"pause_scale":1.10},
        \\ "formant":{"base_f0_hz":188,"open_quotient":0.58},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":220,"gain_db":2.0,"q":0.8},{"type":"peak","freq_hz":3000,"gain_db":2.0,"q":1.2}],"saturation":{"mode":"tape","drive":0.10},"reverb":{"preset":"medium_room","wet":0.20,"predelay_ms":22},"divine_layer":{"enabled":true,"sub_octave_db":-26,"chorus_wet":0.10},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "settlers.council",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.council","name":"The Council","description":"Grand chronicler of the Trial of the Gods","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_george","weight":0.65},{"voice":"bm_lewis","weight":0.35}],"traits":{"age":0.50,"depth":0.55,"warmth":0.35,"expressiveness":1.20}},
        \\ "prosody":{"speaking_rate":0.91,"pitch_semitones":-1.5,"formant_shift":0.95,"pause_scale":1.15},
        \\ "formant":{"base_f0_hz":102,"open_quotient":0.55},
        \\ "fx":{"reverb":{"preset":"large_hall","wet":0.24,"predelay_ms":30},"divine_layer":{"enabled":true,"sub_octave_db":-24,"chorus_wet":0.08},"loudness_lufs":-16.0}}
        ,
    },
    .{
        .id = "settlers.marcus",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.marcus","name":"Marcus","description":"Roman Master Architect — warm, friendly, energetic","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"am_michael","weight":0.55},{"voice":"bm_george","weight":0.45}],"traits":{"age":0.10,"depth":0.20,"warmth":0.40,"expressiveness":1.25}},
        \\ "prosody":{"speaking_rate":1.02,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":122,"open_quotient":0.56},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":2600,"gain_db":2.0,"q":1.2}],"reverb":{"preset":"small_room","wet":0.06},"loudness_lufs":-16.0},
        \\ "styles":{"welcoming":{"speaking_rate":1.02,"expressiveness":1.30},"urgent":{"speaking_rate":1.10,"pitch_semitones":1.0,"expressiveness":1.40},"celebrating":{"speaking_rate":1.04,"pitch_semitones":0.8,"expressiveness":1.45}}}
        ,
    },
    .{
        .id = "settlers.imhotep",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.imhotep","name":"Imhotep","description":"Royal Scribe of the Nile — calm, scholarly, measured","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_daniel","weight":0.60},{"voice":"am_adam","weight":0.40}],"traits":{"age":0.25,"depth":0.25,"warmth":0.35,"expressiveness":1.05}},
        \\ "prosody":{"speaking_rate":0.95,"pitch_semitones":-0.5,"formant_shift":0.99},
        \\ "formant":{"base_f0_hz":116,"open_quotient":0.57},
        \\ "fx":{"reverb":{"preset":"small_room","wet":0.10},"loudness_lufs":-16.0},
        \\ "styles":{"urgent":{"speaking_rate":1.06,"pitch_semitones":0.5,"expressiveness":1.30},"celebrating":{"speaking_rate":0.98,"expressiveness":1.25}}}
        ,
    },
    .{
        .id = "settlers.master_shen",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.master_shen","name":"Master Shen","description":"Imperial Strategist — poised elder wisdom","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"bm_lewis","weight":0.65},{"voice":"bm_daniel","weight":0.35}],"traits":{"age":0.60,"depth":0.30,"warmth":0.30,"rasp":0.16,"expressiveness":1.00}},
        \\ "prosody":{"speaking_rate":0.90,"pitch_semitones":-1.0,"formant_shift":0.96,"pause_scale":1.12},
        \\ "formant":{"base_f0_hz":108,"open_quotient":0.60},
        \\ "fx":{"saturation":{"mode":"tube","drive":0.08},"reverb":{"preset":"small_room","wet":0.10},"loudness_lufs":-16.0},
        \\ "styles":{"urgent":{"speaking_rate":1.02,"pitch_semitones":0.0,"expressiveness":1.25}}}
        ,
    },
    .{
        .id = "settlers.lyra",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.lyra","name":"Lyra","description":"Highland Pathfinder — spirited, swift, confident","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"af_nova","weight":0.55},{"voice":"af_sky","weight":0.45}],"traits":{"age":-0.20,"depth":-0.10,"warmth":0.30,"expressiveness":1.30}},
        \\ "prosody":{"speaking_rate":1.05,"pitch_semitones":0.5,"formant_shift":1.03},
        \\ "formant":{"base_f0_hz":218,"open_quotient":0.59},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3500,"gain_db":2.5,"q":1.3}],"reverb":{"preset":"small_room","wet":0.06},"loudness_lufs":-16.0},
        \\ "styles":{"urgent":{"speaking_rate":1.12,"pitch_semitones":1.5,"expressiveness":1.45},"celebrating":{"speaking_rate":1.08,"pitch_semitones":1.0,"expressiveness":1.45}}}
        ,
    },
    .{
        .id = "settlers.alert_en",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.alert_en","name":"Settlement Alerts (EN)","description":"Crisp English tactical settlement alerts","locale":"en","engine":"auto",
        \\ "identity":{"blend":[{"voice":"af_heart","weight":0.60},{"voice":"af_bella","weight":0.40}]},
        \\ "prosody":{"speaking_rate":1.04,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":205,"open_quotient":0.58},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3200,"gain_db":3.0,"q":1.3}],"reverb":{"preset":"none","wet":0.0},"loudness_lufs":-14.0}}
        ,
    },
    .{
        .id = "settlers.alert_de",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.alert_de","name":"Siedlungsmeldungen (DE)","description":"Klare deutsche taktische Meldungen","locale":"de","engine":"vits","vits_model":"piper-de-thorsten",
        \\ "prosody":{"speaking_rate":1.02,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":128,"open_quotient":0.56},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3100,"gain_db":2.5,"q":1.3}],"reverb":{"preset":"none","wet":0.0},"loudness_lufs":-14.0}}
        ,
    },
    .{
        .id = "settlers.alert_fr",
        .pack_name = "settlers-iii",
        .json =
        \\{"id":"settlers.alert_fr","name":"Alertes de Colonie (FR)","description":"Alertes tactiques françaises claires","locale":"fr","engine":"vits","vits_model":"piper-fr-siwis",
        \\ "identity":{"blend":[{"voice":"ff_siwis","weight":1.0}]},
        \\ "prosody":{"speaking_rate":1.02,"pitch_semitones":0.0,"formant_shift":1.00},
        \\ "formant":{"base_f0_hz":200,"open_quotient":0.60},
        \\ "fx":{"eq":[{"type":"peak","freq_hz":3200,"gain_db":2.5,"q":1.3}],"reverb":{"preset":"none","wet":0.0},"loudness_lufs":-14.0}}
        ,
    },
};

pub const VoiceAlias = struct {
    alias: [:0]const u8,
    target_id: [:0]const u8,
};

/// Canonical OpenAI TTS voice aliases (`alloy`, `echo`, `fable`, `onyx`, `nova`, `shimmer`,
/// `ash`, `coral`, `sage`, `ballad`, `verse`, `marin`, `cedar`) mapped onto built-in presets.
pub const openai_aliases = [_]VoiceAlias{
    .{ .alias = "alloy", .target_id = "hero_female" },
    .{ .alias = "echo", .target_id = "hero_male" },
    .{ .alias = "fable", .target_id = "narrator" },
    .{ .alias = "onyx", .target_id = "commander" },
    .{ .alias = "nova", .target_id = "announcer" },
    .{ .alias = "shimmer", .target_id = "ethereal_oracle" },
    .{ .alias = "ash", .target_id = "elder_sage" },
    .{ .alias = "coral", .target_id = "merchant" },
    .{ .alias = "sage", .target_id = "scholar" },
    .{ .alias = "ballad", .target_id = "elder_sage" },
    .{ .alias = "verse", .target_id = "royal_herald" },
    .{ .alias = "marin", .target_id = "hero_female" },
    .{ .alias = "cedar", .target_id = "hero_male" },
};

/// Resolve standard OpenAI TTS voice aliases transparently so drop-in OpenAI SDK clients work
/// with zero changes.
pub fn resolveAlias(id: []const u8) []const u8 {
    for (openai_aliases) |a| {
        if (std.ascii.eqlIgnoreCase(id, a.alias)) return a.target_id;
    }
    return id;
}

pub fn loadBuiltin(allocator: std.mem.Allocator, raw_id: []const u8) !?Voice {
    const id = resolveAlias(raw_id);
    for (builtin_presets) |p| {
        if (std.ascii.eqlIgnoreCase(p.id, id)) {
            var v = try pack.parseVoiceJson(allocator, p.json);
            errdefer v.deinit(allocator);
            // Populate deterministic baseline style vector from blend + traits (overridden when Kokoro voice bank is loaded)
            if (v.style_rows == 0) {
                var style_vec: [voice_mod.style_dim]f32 = undefined;
                if (v.blends.len > 0) {
                    var comps_buf: [16]blend.WeightedVector = undefined;
                    var bases_buf: [16][voice_mod.style_dim]f32 = undefined;
                    const n = @min(v.blends.len, 16);
                    for (0..n) |i| {
                        bases_buf[i] = blend.deterministicBaseStyle(v.blends[i].voice_id);
                        comps_buf[i] = .{
                            .vec = &bases_buf[i],
                            .timbre_weight = v.blends[i].weight,
                            .prosody_weight = if (v.blends[i].prosody_weight >= 0) v.blends[i].prosody_weight else v.blends[i].weight,
                        };
                    }
                    blend.blendStyleVectors(comps_buf[0..n], v.interpolation, &style_vec);
                } else {
                    style_vec = blend.deterministicBaseStyle(v.id);
                }
                blend.applyTraitSculpting(&style_vec, v.traits);
                v.style_rows = 1;
                v.style_vector = try allocator.dupe(f32, &style_vec);
            }
            if (std.mem.eql(u8, p.pack_name, "settlers-iii") and v.lexicon_json == null) {
                v.lexicon_json = try allocator.dupe(u8, settlers_lexicon_json);
            }
            return v;
        }
    }
    return null;
}

test "all 30 built-in presets (18 default + 12 Settlers III) parse cleanly" {
    const a = std.testing.allocator;
    try std.testing.expectEqual(@as(usize, 30), builtin_presets.len);
    for (builtin_presets) |p| {
        var v = (try loadBuiltin(a, p.id)) orelse return error.TestUnexpectedResult;
        defer v.deinit(a);
        try std.testing.expectEqualStrings(p.id, v.id);
        try std.testing.expectEqual(@as(usize, 1), v.style_rows);
    }
    // Case-insensitive lookup + verify every OpenAI alias resolves to a real preset
    var upper = (try loadBuiltin(a, "Settlers.Jupiter")) orelse return error.TestUnexpectedResult;
    defer upper.deinit(a);
    try std.testing.expectEqualStrings("settlers.jupiter", upper.id);
    try std.testing.expectEqualStrings("royal_herald", resolveAlias("verse"));
    for (openai_aliases) |al| {
        var av = (try loadBuiltin(a, al.alias)) orelse return error.TestUnexpectedResult;
        defer av.deinit(a);
        try std.testing.expectEqualStrings(al.target_id, av.id);
    }
}
