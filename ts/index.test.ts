import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'bun:test'
import { TtsEngine, version } from './index'

const pkgVersion = (JSON.parse(readFileSync(new URL('../package.json', import.meta.url), 'utf8')) as { version: string }).version
const [major = 0, minor = 0, patch = 0] = pkgVersion.split('.').map(Number)

describe('zig-tts Bun FFI', () => {
  it('reports matching version', () => {
    expect(version()).toBe(major * 10_000 + minor * 100 + patch)
  })

  it('synthesizes Settlers III Jupiter and encodes WAV & FLAC', () => {
    using engine = TtsEngine.create()
    using jupiter = engine.loadPreset('settlers.jupiter')
    using audio = engine.synthesize(jupiter, 'Salve, Governor! Jupiter watches from Olympus.')
    expect(audio.sampleRate).toBe(24000)
    expect(audio.ipa.length).toBeGreaterThan(5)
    const wav = audio.encode('wav')
    expect(new TextDecoder().decode(wav.slice(0, 4))).toBe('RIFF')
    const flac = audio.encode('flac')
    expect(new TextDecoder().decode(flac.slice(0, 4))).toBe('fLaC')
  })

  it('packs and reloads custom .zvoice containers', () => {
    using engine = TtsEngine.create()
    using lyra = engine.loadPreset('settlers.lyra')
    const packed = lyra.pack()
    expect(new TextDecoder().decode(packed.slice(0, 4))).toBe('ZVCE')
    using reloaded = engine.loadBytes(packed)
    using audio = engine.synthesize(reloaded, 'Well met under the canopy!')
    expect(audio.samples().length).toBeGreaterThan(4000)
  })
})
