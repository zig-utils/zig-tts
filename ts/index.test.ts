import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'bun:test'
import { listPresets, TtsEngine, version } from './index'

const pkgVersion = (JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')) as { version: string }).version
const [major = 0, minor = 0, patch = 0] = pkgVersion.split('.').map(Number)

describe('zig-tts Bun FFI', () => {
  it('reports matching version and enumerates 30 built-in presets', () => {
    expect(version()).toBe(major * 10_000 + minor * 100 + patch)
    const presets = listPresets()
    expect(presets.length).toBe(30)
    expect(presets).toContain('settlers.jupiter')
    expect(presets).toContain('de_narrator')
    expect(presets).toContain('whisper_rogue')
    expect(presets).toContain('narrator')
  })

  it('synthesizes Settlers III Jupiter with options and encodes WAV, FLAC & 48kHz sinc resample', () => {
    using engine = TtsEngine.create()
    using jupiter = engine.loadPreset('settlers.jupiter')
    using audio = engine.synthesize(jupiter, "1st legion, don't falter! We have $50 in gold.", {
      style: 'commanding',
      speed: 1.05,
      sampleRate: 48000,
    })
    expect(audio.sampleRate).toBe(48000)
    expect(audio.durationSeconds).toBeGreaterThan(1.0)
    expect(audio.ipa.length).toBeGreaterThan(5)
    const wav = audio.encode('wav')
    expect(new TextDecoder().decode(wav.slice(0, 4))).toBe('RIFF')
    const flac = audio.encode('flac')
    expect(new TextDecoder().decode(flac.slice(0, 4))).toBe('fLaC')
  })

  it('blends custom voices via SLERP and streams clause-by-clause', () => {
    using engine = TtsEngine.create()
    using custom = engine.blend('olympus_herald', [
      { voiceId: 'settlers.jupiter', weight: 0.6 },
      { voiceId: 'settlers.horus', weight: 0.4 },
    ], { depth: 0.5, warmth: 0.3, pitchSemitones: -1.5 })

    const chunks: number[] = []
    engine.synthesizeStream(custom, 'Salve, Governor! Raise the watchtowers! Victory is ours.', chunk => {
      expect(chunk.sampleRate).toBe(24000)
      chunks.push(chunk.samples.length)
    })
    expect(chunks.length).toBe(3)
    expect(chunks.every(n => n > 2000)).toBe(true)
  })

  it('packs and reloads custom .zvoice containers losslessly', () => {
    using engine = TtsEngine.create()
    using lyra = engine.loadPreset('settlers.lyra')
    const packed = lyra.pack()
    expect(new TextDecoder().decode(packed.slice(0, 4))).toBe('ZVCE')
    using reloaded = engine.loadBytes(packed)
    using audio = engine.synthesize(reloaded, 'Well met under the canopy!')
    expect(audio.samples().length).toBeGreaterThan(4000)
  })
})
