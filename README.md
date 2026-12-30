# zig-tts

A pure-Zig voice creation, sculpting, cloning, and hybrid text-to-speech engine with an interactive Voice Designer Studio, OpenAI-compatible HTTP server, incremental game voice batch compiler, C99 ABI, Bun FFI, and standalone `tts` CLI.

Built with Zig `0.17.1` and exclusively `zig-utils` internal dependencies — zero Python, PyTorch, ONNX Runtime, `espeak-ng`, or `ffmpeg`.

## Highlights

- **Hybrid Synthesis Backends**:
  - **Kokoro-82M** (StyleTTS2 + ALBERT + BiLSTM/AdaIN + iSTFTNet, 24 kHz studio quality) with continuous 256-dim voice style vectors.
  - **VITS / Piper** (relative-attention Transformer + WaveNet normalizing flow + HiFi-GAN) for multilingual English, German, and French (`en`/`de`/`fr`).
  - **Built-In Zero-Download Formant & Glottal Synthesizer** (Klatt 5-formant cascade/parallel vocal tract + Liljencrants-Fant glottal source) working out of the box with zero downloads.
- **100% Pure-Zig G2P**: Locale-aware text normalization (`en`/`de`/`fr` — cardinals up to billions, EN/FR ordinals, fractions, decimal `%`/units & DE/FR decimal commas, number ranges, semver versions, ALL-CAPS & plural acronyms, ISO dates, localized currency & K/M/B scales, times with `Uhr`/`heures`/`o'clock`, math operators, emails & URLs, units, Roman numerals, abbreviations), W3C SSML subset (`<speak>`, `<p>`, `<s>`, `<prosody rate/pitch/volume>`, `<break strength/time>`, `<sub>`, `<say-as>`, `<emphasis level>`, `<ipa>`) & Misaki `[word](/ipa/)`, O(1) ASCII Kokoro vocab lookup, UTF-8 Latin-1 case folding, English morphology, German compounds, French clitic elisions, custom game lexicons, and `.zlex` binary dictionaries.
- **First-Class Voice Creation**: Lossless `.voice.json` recipes & SHA-256-verified `.zvoice` binary packs (`META`/`STYL`/`VITS`/`LEXI`), SLERP multi-voice blending, Gram-Schmidt orthonormal semantic trait sculpting, per-voice `pause_scale` & delivery styles (`calm`, `dramatic`, `whisper`, `commanding`, ...), zero-shot & few-shot `AdamW` reference audio voice cloning, and a `zig-audio` mastering FX rack (EQ, de-esser, compressor, tape/tube warmth, spatial/divine reverb, EBU R128 LUFS normalization, brickwall limiter, Kaiser-sinc resampling, WAV/FLAC/AIFF/ADPCM/PCM export).
- **30 Ready-to-Use Voices**: 18 general-purpose voices (`narrator`, `announcer`, `hero_male`, `hero_female`, `elder_sage`, `youth_scout`, `commander`, `scholar`, `merchant`, `villain_deep`, `ethereal_oracle`, `retro_synth`, `whisper_rogue`, `battle_dwarf`, `royal_herald`, `sci_fi_ai`, `de_narrator`, `fr_narrator`), 13 OpenAI voice aliases (`alloy`, `echo`, `fable`, `onyx`, `nova`, `shimmer`, `ash`, `ballad`, `coral`, `sage`, `verse`, `cedar`, `marin`), plus the 12-voice **Settlers III** character cast.
- **Delivery Surfaces**: `tts` CLI (`speak --stats --pause-scale`, `phonemize --json`, `analyze --json`, `voice list|aliases|similar|diff|validate|blend|clone`, `batch`, `dialogue`, `studio`, `serve`, `models list|get|verify|quantize`), interactive `tts studio` web designer, OpenAI-compatible `tts serve` (`/v1/audio/speech`, `/openapi.json`, `/api/aliases`, `/api/analyze`, `/api/voices/:id/similar`, `/api/voices/:id/similarity`, `/api/voice/validate`, `/api/dialogue?format=vtt|srt`, `/api/metrics`), incremental SHA-256 `tts batch` game compiler (multi-format audio + WebVTT/SRT + 16-bin `lipSync`), versioned C99 ABI (`include/zig_tts.h`), and zero-copy Bun FFI (`ts/index.ts`).

## Quick Start

```sh
zig build -Doptimize=fast
./zig-out/bin/tts speak "Salve, Governor! Jupiter watches from Olympus." --voice settlers.marcus -o marcus.wav
./zig-out/bin/tts dialogue scene.json -o scene.wav --vtt scene.vtt --srt scene.srt
./zig-out/bin/tts studio --port 8765
./zig-out/bin/tts serve --port 8080
```
