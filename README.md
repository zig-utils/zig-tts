# zig-tts

A pure-Zig voice creation, sculpting, cloning, and hybrid text-to-speech engine with an interactive Voice Designer Studio, OpenAI-compatible HTTP server, incremental game voice batch compiler, C99 ABI, Bun FFI, and standalone `tts` CLI.

Built with Zig `0.17.1` and exclusively `zig-utils` internal dependencies — zero Python, PyTorch, ONNX Runtime, `espeak-ng`, or `ffmpeg`.

## Highlights

- **Hybrid Synthesis Backends**:
  - **Kokoro-82M** (StyleTTS2 + ALBERT + BiLSTM/AdaIN + iSTFTNet, 24 kHz studio quality) with continuous 256-dim voice style vectors.
  - **VITS / Piper** (relative-attention Transformer + WaveNet normalizing flow + HiFi-GAN) for multilingual English, German, and French (`en`/`de`/`fr`).
  - **Built-In Zero-Download Formant & Glottal Synthesizer** (Klatt 5-formant cascade/parallel vocal tract + Liljencrants-Fant glottal source) working out of the box with zero downloads.
- **100% Pure-Zig G2P**: Locale-aware text normalization (`en`/`de`/`fr`), SSML-lite & Misaki `[word](/ipa/)` markup, custom game lexicons, compact `.zlex` binary DAWG dictionaries, and orthographic letter-to-sound rules.
- **First-Class Voice Creation**: `.voice.json` recipes & `.zvoice` binary packs, SLERP multi-voice blending, semantic PCA trait sculpting, zero-shot & few-shot reference audio voice cloning, and a `zig-audio` mastering FX rack (EQ, de-esser, compressor, tape/tube warmth, spatial/divine reverb, EBU R128 LUFS normalization, brickwall limiter).
- **Ready-to-Use Voices**: 12 built-in general-purpose voices + dedicated **Settlers III** character cast (Jupiter, Horus, Ch'ih-Yu, Q'nqüra, The Council, Marcus, Imhotep, Master Shen, Lyra, and `en`/`de`/`fr` alerts).
- **Delivery Surfaces**: `tts` CLI, interactive `tts studio` web designer, OpenAI-compatible `tts serve` (`/v1/audio/speech`), `tts batch` game asset compiler, versioned C99 ABI (`include/zig_tts.h`), and zero-copy Bun FFI (`ts/index.ts`).

## Quick Start

```sh
zig build -Doptimize=fast
./zig-out/bin/tts speak "Salve, Governor! Jupiter watches from Olympus." --voice settlers.marcus -o marcus.wav
./zig-out/bin/tts studio --port 8765
./zig-out/bin/tts serve --port 8080
```
