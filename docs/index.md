---
title: zig-tts
description: Pure-Zig voice creation, sculpting, cloning, and hybrid TTS engine with Voice Designer Studio, OpenAI HTTP API, and game batch pipeline.
---

# zig-tts

A pure-Zig voice creation, sculpting, cloning, and hybrid text-to-speech engine built on `zig-tensor` and `zig-audio` with exclusively internal `zig-utils` dependencies — zero Python, PyTorch, ONNX Runtime, `espeak-ng`, or `ffmpeg`.

## Highlights

- **Hybrid Synthesis**: Kokoro-82M (`StyleTTS2` + `ALBERT` + `BiLSTM/AdaIN` + `iSTFTNet`, 24 kHz), VITS/Piper (`en`/`de`/`fr`), and a built-in zero-download Klatt/LF 5-formant synthesizer with diphthong glides, nasal anti-formant zeros, VOT bursts, micro-vibrato, and phrase-final cadence.
- **100% Pure-Zig G2P**: English/German/French normalizer (cardinals up to billions, EN/FR ordinals, fractions, decimal `%`/units & DE/FR decimal commas, number ranges, semver versions, ALL-CAPS & plural acronyms, ISO dates, localized currencies & K/M/B scales, times with `Uhr`/`heures`/`o'clock`, math operators, emails & URLs, units, Roman numerals, contractions), UTF-8 Latin-1 case folding, O(1) ASCII Kokoro vocab lookup, English morphology, German compound splitting, French clitic elisions, W3C SSML subset (`<speak>`, `<p>`, `<s>`, `<prosody rate/pitch/volume>`, `<break strength/time>`, `<sub>`, `<say-as>`, `<emphasis level>`, `<ipa>`), Misaki `[word](/ipa/)`, and `.zlex` binary lexicons.
- **Voice Creation & Cloning**: 30 ready-to-use voices (18 general-purpose defaults + 12 Settlers III characters) with named delivery styles (`calm`, `dramatic`, `whisper`, `commanding`, ...) and 13 OpenAI aliases (`alloy`, `echo`, `fable`, `onyx`, `nova`, `shimmer`, `ash`, `ballad`, `coral`, `sage`, `verse`, `cedar`, `marin`), SLERP multi-voice blending, Gram-Schmidt orthonormal semantic trait sculpting, per-voice `pause_scale`, WAV/FLAC/AIFF/OGG zero-shot & few-shot `AdamW` cloning, lossless `.voice.json` & SHA-256-verified `.zvoice` containers (`META`/`STYL`/`VITS`/`LEXI`).
- **Mastering FX Rack**: `zig-audio` Parametric EQ, De-esser, Compressor, Tape/Tube saturation, envelope-gated Divine sub-octave & fractional-delay chorus, room-scaled spatial Reverb, two-pass post-limiter EBU R128 LUFS normalization, Brickwall Limiter, PCM telemetry (`analyzePcm`), Kaiser-windowed sinc resampling, and WAV/FLAC/AIFF/ADPCM/PCM export.
- **Delivery Surfaces**: `tts` CLI (`speak --stats --pause-scale`, `phonemize --json`, `analyze --json`, `voice list|aliases|similar|diff|validate|blend|clone`, `models list|get|verify|quantize`), local `tts studio` Voice Designer web UI (with nearest-voice jump chips, 3-voice SLERP mixer + live cosine similarity, `pause_scale` slider, live waveform, delivery style & sample-rate selectors, WAV/FLAC/AIFF download, A/B compare, stereo scene VTT/SRT export, and 5s mic recorder), OpenAI-compatible `tts serve` (`/v1/audio/speech` with `stream: true`, `instructions`, and inline `voiceA:0.6+voiceB:0.4` blending; `/openapi.json`, `/api/aliases`, `/api/analyze`, `/api/voices/:id/similar`, `/api/voices/:id/similarity`, `/api/voice/validate`, `/api/dialogue?format=vtt|srt`), incremental SHA-256 `tts batch` game compiler with per-cue overrides, WebVTT/SRT captions & 16-bin RMS `lipSync` envelopes, C99 ABI (`include/zig_tts.h`), and Bun FFI (`ts/index.ts`).

## Quick Start

```sh
zig build -Doptimize=fast

# Speak to WAV/FLAC or live audio (--play)
./zig-out/bin/tts speak "Salve, Governor! Raise the watchtowers!" --voice settlers.jupiter -o jupiter.wav --play

# Pipe stdin or inspect IPA
echo "1st legion, don't falter! We have \$50.25 at 9:05." | ./zig-out/bin/tts speak --stdin --voice settlers.marcus -o line.wav
./zig-out/bin/tts phonemize "Goldmine und Sägewerk" --locale de

# Create custom blended or cloned voices
./zig-out/bin/tts voice blend --from settlers.jupiter:0.6 --from settlers.horus:0.4 --name olympus -o olympus.zvoice
./zig-out/bin/tts voice clone --ref sample.flac --name hero -o hero.zvoice

# Launch the interactive Voice Designer Studio or OpenAI HTTP server
./zig-out/bin/tts studio --port 8765
./zig-out/bin/tts serve --port 8080
```

## Bun TypeScript SDK

```ts
import { listPresets, TtsEngine } from 'zig-tts'

using engine = TtsEngine.create({ threads: 2 })
console.log(listPresets()) // 30 built-in voices

using custom = engine.blend('olympus', [
  { voiceId: 'settlers.jupiter', weight: 0.6 },
  { voiceId: 'settlers.horus', weight: 0.4 },
], { depth: 0.5, warmth: 0.3 })

engine.synthesizeStream(custom, 'Salve, Governor! Victory is ours.', chunk => {
  console.log(`clause ${chunk.clauseIndex + 1}/${chunk.totalClauses}: ${chunk.samples.length} samples`)
})
```
