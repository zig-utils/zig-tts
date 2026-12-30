import { readFileSync } from 'node:fs'
import { describe, expect, it } from 'bun:test'
import { analyzeAudioBytes, analyzePcm, listPresets, resolveAlias, stripMarkup, TtsEngine, version } from './index'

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

  it('resolves OpenAI voice aliases, phonemizes EN/DE/FR, clones from WAV bytes, and renders stereo dialogue', () => {
    using engine = TtsEngine.create()
    // OpenAI voice name compatibility
    using alloy = engine.loadPreset('alloy')
    using onyx = engine.loadPreset('onyx')
    using shimmer = engine.loadPreset('shimmer')
    using refAudio = engine.synthesize(onyx, 'We march at dawn, Governor! Hold the eastern ridge and defend the harbor.')
    const refWav = refAudio.encode('wav')

    // Zero-shot + few-shot clone directly from WAV bytes
    using cloned = engine.cloneFromAudioBytes('cloned_onyx', refWav, 10)
    using clonedAud = engine.synthesize(cloned, 'Orders received!')
    expect(clonedAud.samples().length).toBeGreaterThan(3000)

    // Multilingual G2P phonemization + runtime custom lexicon overrides
    engine.addPronunciation('Zigtropolis', 'zɪɡˈtɹɑpəlɪs', 'en')
    engine.loadLexiconJson({ en: { Hyperzig: 'ˈhaɪpəɹzɪɡ' } }, 'en')
    expect(engine.phonemize('Zigtropolis Hyperzig', 'en')).toContain('zɪɡˈtɹɑpəlɪs')
    expect(engine.phonemize('Hyperzig', 'en')).toContain('ˈhaɪpəɹzɪɡ')

    const ipaEn = engine.phonemize("We've won $100!", 'en')
    const ipaDe = engine.phonemize('Guten Tag, Siedler!', 'de')
    const ipaFr = engine.phonemize('Bonjour le monde!', 'fr')
    expect(ipaEn.length).toBeGreaterThan(4)
    expect(ipaDe.length).toBeGreaterThan(4)
    expect(ipaFr.length).toBeGreaterThan(4)

    // Stereo multi-speaker dialogue + synchronized WebVTT & SRT
    const script = {
      sample_rate: 24000,
      stereo: true,
      turns: [
        { voice: 'settlers.jupiter', speaker: 'Jupiter', text: 'Rome endures!', pan: -0.45, pause_after_ms: 150 },
        { voice: 'settlers.horus', speaker: 'Horus', text: 'By the golden sun!', pan: 0.45, pause_after_ms: 0 },
      ],
    }
    const { wav, vtt } = engine.renderDialogue(script)
    expect(new TextDecoder().decode(wav.slice(0, 4))).toBe('RIFF')
    expect(vtt).toContain('WEBVTT')
    expect(vtt).toContain('<v Jupiter>')
    expect(vtt).toContain('<v Horus>')

    const { srt } = engine.renderDialogueSrt(script)
    expect(srt).toContain('1\n00:00:00,000 -->')
    expect(srt).toContain('Jupiter: Rome endures!')

    // Voice JSON export, metadata getters, style cosine similarity, AIFF export, & audio telemetry
    const recipeJson = JSON.parse(onyx.toJson()) as { id: string }
    expect(recipeJson.id).toBe('commander')
    expect(onyx.id).toBe('commander')
    expect(onyx.name.length).toBeGreaterThan(0)
    expect(onyx.locale).toBe('en')
    expect(onyx.similarityTo(onyx)).toBeCloseTo(1.0, 4)
    expect(Math.abs(onyx.similarityTo(alloy))).toBeLessThan(0.99)
    expect(refAudio.truePeakDb).toBeLessThanOrEqual(-0.9)
    expect(refAudio.rtf).toBeGreaterThanOrEqual(0)
    expect(refAudio.engine).toBe('formant')
    const aiff = refAudio.encode('aiff')
    expect(new TextDecoder().decode(aiff.slice(0, 4))).toBe('FORM')

    // Utility exports: resolveAlias, stripMarkup, analyzePcm, analyzeAudioBytes, listStyles, audio.analyze
    expect(resolveAlias('verse')).toBe('royal_herald')
    expect(stripMarkup('<speak>Hail [Q\'nqüra](/kənˈkjʊəɹə/)!<break strength="strong"/></speak>')).toBe("Hail Q'nqüra!")
    expect(onyx.listStyles().length).toBeGreaterThan(0)
    expect(engine.hasKokoro).toBe(false)
    expect(engine.hasVits).toBe(false)
    const stats = refAudio.analyze()
    expect(stats.durationSeconds).toBeGreaterThan(1.0)
    expect(stats.peakDb).toBeLessThanOrEqual(-0.5)
    expect(stats.clippedSamples).toBe(0)
    expect(analyzePcm(refAudio.samples(), refAudio.sampleRate).rmsDb).toBeCloseTo(stats.rmsDb, 3)
    const wavStats = analyzeAudioBytes(refWav)
    expect(wavStats.durationSeconds).toBeCloseTo(stats.durationSeconds, 2)
    expect(wavStats.rmsDb).toBeCloseTo(stats.rmsDb, 1)

    // Empty-input guards, nearest-voice discovery, and use-after-dispose checks
    expect(stripMarkup('')).toBe('')
    expect(engine.phonemize('')).toBe('')
    expect(analyzePcm(new Float32Array(0), 24000).durationSeconds).toBe(0)
    const nearest = engine.findSimilar(onyx, 3)
    expect(nearest.length).toBe(3)
    expect(nearest[0]!.cosineSimilarity).toBeGreaterThanOrEqual(nearest[1]!.cosineSimilarity)
    expect(shimmer.isDisposed).toBe(false)
    shimmer.dispose()
    expect(shimmer.isDisposed).toBe(true)
    expect(() => shimmer.id).toThrow(/disposed/)
    clonedAud.dispose()
    expect(clonedAud.isDisposed).toBe(true)
    expect(() => clonedAud.sampleRate).toThrow(/disposed/)
  })
})
