//! `zig-tts` (`tts` module):
//! Pure-Zig voice creation, sculpting, cloning, and hybrid neural (Kokoro-82M, VITS/Piper) +
//! zero-download Klatt/LF formant text-to-speech engine, character mastering FX rack (`zig-audio`),
//! pure-Zig EN/DE/FR G2P, and batch game asset compiler.
const std = @import("std");
const build_options = @import("build_options");

pub const version = std.SemanticVersion.parse(build_options.version) catch unreachable;
pub const use_accelerate: bool = build_options.use_accelerate;
pub const use_metal: bool = build_options.use_metal;

pub const cpu = @import("cpu.zig");

pub const g2p = struct {
    pub const vocab = @import("g2p/vocab.zig");
    pub const normalize = @import("g2p/normalize.zig");
    pub const markup = @import("g2p/markup.zig");
    pub const lexicon = @import("g2p/lexicon.zig");
    pub const rules_en = @import("g2p/rules_en.zig");
    pub const rules_de = @import("g2p/rules_de.zig");
    pub const rules_fr = @import("g2p/rules_fr.zig");
    pub const frontend = @import("g2p/frontend.zig");
};

pub const voice = struct {
    pub const Voice = @import("voice/Voice.zig");
    pub const blend = @import("voice/blend.zig");
    pub const pack = @import("voice/pack.zig");
    pub const presets = @import("voice/presets.zig");
    pub const clone = @import("voice/clone.zig");
};

pub const engine = struct {
    pub const formant = @import("engine/formant/FormantSynth.zig");
    pub const glottal = @import("engine/formant/glottal.zig");
    pub const phonemes = @import("engine/formant/phonemes.zig");
    pub const kokoro = @import("engine/kokoro/KokoroModel.zig");
    pub const vits = @import("engine/vits/VitsModel.zig");
    pub const Engine = @import("engine/Engine.zig");
    pub const StreamChunk = Engine.StreamChunk;
    pub const StreamCallback = Engine.StreamCallback;
};

pub const fx = struct {
    pub const Chain = @import("fx/Chain.zig");
    pub const master = @import("fx/master.zig");
};

pub const model = struct {
    pub const hub = @import("model/hub.zig");
};

pub const batch = struct {
    pub const Pipeline = @import("batch/Pipeline.zig");
    pub const Dialogue = @import("batch/Dialogue.zig");
};

// Top-level convenience aliases
pub const TtsEngine = engine.Engine.TtsEngine;
pub const EngineOptions = engine.Engine.EngineOptions;
pub const SynthOptions = engine.Engine.SynthOptions;
pub const StreamChunk = engine.Engine.StreamChunk;
pub const StreamCallback = engine.Engine.StreamCallback;
pub const AudioResult = engine.Engine.AudioResult;
pub const Voice = voice.Voice.Voice;
pub const Locale = g2p.vocab.Locale;
pub const OutputFormat = fx.master.OutputFormat;

test {
    std.testing.refAllDecls(@This());
    std.testing.refAllDecls(g2p);
    std.testing.refAllDecls(voice);
    std.testing.refAllDecls(engine);
    std.testing.refAllDecls(fx);
    std.testing.refAllDecls(model);
    std.testing.refAllDecls(batch);
}
