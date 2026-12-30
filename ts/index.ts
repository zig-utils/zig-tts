/**
 * Bun FFI binding for `zig-tts` (`libzig-tts`).
 *
 * Looks up `zig-out/lib` first, then `prebuilt/<platform>/`, providing zero-copy voice preset
 * discovery, SLERP voice blending, custom voice cloning, full synthesis options, clause-by-clause
 * streaming, and explicit `Symbol.dispose` (`using`) cleanup.
 */
import { existsSync } from 'node:fs'
import { arch, platform } from 'node:os'
import { join } from 'node:path'
import { CString, dlopen, FFIType, JSCallback, ptr, suffix, toArrayBuffer } from 'bun:ffi'

const NAME = 'zig-tts'
const LIB_FILE = suffix === 'dll' ? `${NAME}.dll` : `lib${NAME}.${suffix}`
const BIN_FILE = platform() === 'win32' ? 'tts.exe' : 'tts'

export function platformSlug(): string | null {
  const key = `${platform()}-${arch()}`
  const slugs: Record<string, string> = {
    'darwin-arm64': 'darwin-arm64',
    'darwin-x64': 'darwin-x64',
    'linux-arm64': 'linux-arm64',
    'linux-x64': 'linux-x64',
    'win32-x64': 'windows-x64',
    'win32-arm64': 'windows-arm64',
    'freebsd-x64': 'freebsd-x64',
  }
  return slugs[key] ?? null
}

export function candidatePaths(root = join(import.meta.dir, '..')): string[] {
  const slug = platformSlug()
  const paths = [join(root, 'zig-out', 'lib', LIB_FILE), join(root, 'zig-out', 'bin', LIB_FILE)]
  if (slug) paths.push(join(root, 'prebuilt', slug, LIB_FILE))
  return paths
}

export function ttsBinaryPath(root = join(import.meta.dir, '..')): string | null {
  const slug = platformSlug()
  const paths = [join(root, 'zig-out', 'bin', BIN_FILE)]
  if (slug) paths.push(join(root, 'prebuilt', slug, BIN_FILE))
  return paths.find(p => existsSync(p)) ?? null
}

const symbols = {
  ztts_version_v1: { args: [], returns: FFIType.u32 },
  ztts_last_error_v1: { args: [], returns: FFIType.ptr },
  ztts_preset_count_v1: { args: [], returns: FFIType.u64 },
  ztts_preset_id_v1: { args: [FFIType.u64], returns: FFIType.ptr },
  ztts_resolve_alias_v1: { args: [FFIType.cstring], returns: FFIType.ptr },
  ztts_strip_markup_v1: { args: [FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_analyze_pcm_v1: { args: [FFIType.ptr, FFIType.u64, FFIType.u32, FFIType.ptr], returns: FFIType.i32 },
  ztts_analyze_audio_bytes_v1: { args: [FFIType.ptr, FFIType.u64, FFIType.ptr], returns: FFIType.i32 },
  ztts_engine_create_v1: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_engine_has_kokoro_v1: { args: [FFIType.ptr], returns: FFIType.bool },
  ztts_engine_has_vits_v1: { args: [FFIType.ptr], returns: FFIType.bool },
  ztts_engine_load_kokoro_bytes_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64], returns: FFIType.i32 },
  ztts_engine_load_vits_bytes_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64], returns: FFIType.i32 },
  ztts_engine_add_lexicon_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.cstring, FFIType.cstring], returns: FFIType.i32 },
  ztts_engine_load_lexicon_json_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.cstring], returns: FFIType.i32 },
  ztts_engine_destroy_v1: { args: [FFIType.ptr], returns: FFIType.void },
  ztts_voice_load_preset_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_load_bytes_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_blend_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_clone_pcm_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr, FFIType.u64, FFIType.u32, FFIType.u32, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_clone_bytes_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr, FFIType.u64, FFIType.u32, FFIType.ptr], returns: FFIType.i32 },
  ztts_phonemize_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.cstring, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_render_dialogue_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_render_dialogue_srt_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_to_json_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_pack_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_similarity_v1: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.f32 },
  ztts_voice_style_count_v1: { args: [FFIType.ptr], returns: FFIType.u64 },
  ztts_voice_style_name_v1: { args: [FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_id_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_name_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_locale_v1: { args: [FFIType.ptr], returns: FFIType.ptr },
  ztts_voice_destroy_v1: { args: [FFIType.ptr], returns: FFIType.void },
  ztts_synthesize_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_synthesize_stream_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_audio_samples_v1: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.ptr },
  ztts_audio_sample_rate_v1: { args: [FFIType.ptr], returns: FFIType.u32 },
  ztts_audio_ipa_v1: { args: [FFIType.ptr], returns: FFIType.ptr },
  ztts_audio_lufs_v1: { args: [FFIType.ptr], returns: FFIType.f32 },
  ztts_audio_true_peak_db_v1: { args: [FFIType.ptr], returns: FFIType.f32 },
  ztts_audio_rtf_v1: { args: [FFIType.ptr], returns: FFIType.f64 },
  ztts_audio_engine_v1: { args: [FFIType.ptr], returns: FFIType.u32 },
  ztts_audio_encode_v1: { args: [FFIType.ptr, FFIType.u32, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_bytes_free_v1: { args: [FFIType.ptr, FFIType.u64], returns: FFIType.void },
  ztts_audio_destroy_v1: { args: [FFIType.ptr], returns: FFIType.void },
} as const

function load() {
  const paths = candidatePaths()
  const found = paths.find(p => existsSync(p))
  if (!found) {
    throw new Error(`zig-tts: no native library for ${platform()}-${arch()}. Run \`zig build lib\`.`)
  }
  return dlopen(found, symbols)
}

const lib = load()

export const Format = {
  wav: 0,
  wavF32: 1,
  flac: 2,
  adpcm: 3,
  pcmS16: 4,
  pcmF32: 5,
  aiff: 6,
} as const

export type AudioFormatName = keyof typeof Format

export const EngineKind = {
  auto: 0,
  kokoro: 1,
  vits: 2,
  formant: 3,
} as const

export interface SynthOptions {
  engine?: keyof typeof EngineKind
  locale?: 'en' | 'de' | 'fr'
  style?: string
  speed?: number
  pitchSemitones?: number
  sampleRate?: number
  seed?: number
  applyFx?: boolean
  strictMarkup?: boolean
}

export interface BlendEntry {
  voiceId: string
  weight: number
  prosodyWeight?: number
}

export interface VoiceTraits {
  age?: number
  depth?: number
  warmth?: number
  rasp?: number
  breathiness?: number
  expressiveness?: number
  speakingRate?: number
  pitchSemitones?: number
  formantShift?: number
}

export interface StreamChunk {
  samples: Float32Array
  sampleRate: number
  clauseIndex: number
  totalClauses: number
}

export interface DialogueTurn {
  voice: string
  speaker?: string
  text: string
  style?: string
  locale?: 'en' | 'de' | 'fr'
  speed?: number
  pitch_semitones?: number
  seed?: number
  pan?: number
  gain?: number
  pause_after_ms?: number
}

export interface SimilarVoiceMatch {
  id: string
  name: string
  cosineSimilarity: number
}

export interface DialogueScript {
  sample_rate?: number
  stereo?: boolean
  turns: DialogueTurn[]
}

export interface EngineCreateOptions {
  threads?: number
  allowFallback?: boolean
}

export interface DialogueOutput {
  wav: Uint8Array
  vtt: string
}

export interface AudioStats {
  rmsDb: number
  peakDb: number
  silenceRatio: number
  durationSeconds: number
  clippedSamples: number
}

export interface DialogueSrtOutput {
  wav: Uint8Array
  srt: string
}

export class TtsError extends Error {
  constructor(public readonly status: number, detail?: string) {
    super(`zig-tts failed (status ${status})${detail ? `: ${detail}` : ''}`)
  }
}

function lastError(): string {
  const p = lib.symbols.ztts_last_error_v1()
  return p ? new CString(p).toString() : ''
}

export function version(): number {
  return lib.symbols.ztts_version_v1()
}

export function listPresets(): string[] {
  const count = Number(lib.symbols.ztts_preset_count_v1())
  const out: string[] = []
  for (let i = 0; i < count; i++) {
    const p = lib.symbols.ztts_preset_id_v1(i)
    if (p) out.push(new CString(p).toString())
  }
  return out
}

export function resolveAlias(voiceId: string): string {
  const buf = Buffer.from(`${voiceId}\0`)
  const p = lib.symbols.ztts_resolve_alias_v1(buf)
  return p ? new CString(p).toString() : voiceId
}

export function stripMarkup(text: string): string {
  if (text.length === 0) return ''
  const bytes = new TextEncoder().encode(text)
  const rc = lib.symbols.ztts_strip_markup_v1(ptr(bytes), bytes.length, ptr(outPtr), ptr(outLen))
  if (rc !== 0) throw new TtsError(rc, lastError())
  const p = Number(outPtr[0]!)
  const len = Number(outLen[0]!)
  const str = len > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))) : ''
  if (p && len > 0) lib.symbols.ztts_bytes_free_v1(p, len)
  return str
}

export function analyzePcm(samples: Float32Array, sampleRate: number): AudioStats {
  if (samples.length === 0 || sampleRate <= 0) {
    return { rmsDb: -100, peakDb: -100, silenceRatio: 1, durationSeconds: 0, clippedSamples: 0 }
  }
  // Layout of ztts_audio_stats_v1 (32 bytes on 64-bit: u32 size, f32 rms, f32 peak, f32 silence, f64 dur, u64 clipped)
  const buf = new ArrayBuffer(32)
  const dv = new DataView(buf)
  dv.setUint32(0, 32, true)
  const rc = lib.symbols.ztts_analyze_pcm_v1(ptr(samples), samples.length, sampleRate, ptr(buf))
  if (rc !== 0) throw new TtsError(rc, lastError())
  return {
    rmsDb: dv.getFloat32(4, true),
    peakDb: dv.getFloat32(8, true),
    silenceRatio: dv.getFloat32(12, true),
    durationSeconds: dv.getFloat64(16, true),
    clippedSamples: Number(dv.getBigUint64(24, true)),
  }
}

export function analyzeAudioBytes(audioBytes: Uint8Array): AudioStats {
  if (audioBytes.length === 0) throw new TtsError(1, 'Empty audio buffer')
  const buf = new ArrayBuffer(32)
  const dv = new DataView(buf)
  dv.setUint32(0, 32, true)
  const rc = lib.symbols.ztts_analyze_audio_bytes_v1(ptr(audioBytes), audioBytes.length, ptr(buf))
  if (rc !== 0) throw new TtsError(rc, lastError())
  return {
    rmsDb: dv.getFloat32(4, true),
    peakDb: dv.getFloat32(8, true),
    silenceRatio: dv.getFloat32(12, true),
    durationSeconds: dv.getFloat64(16, true),
    clippedSamples: Number(dv.getBigUint64(24, true)),
  }
}

function encodeSynthOptions(opts?: SynthOptions): { buf: ArrayBuffer, keep: Uint8Array[] } | null {
  if (!opts) return null
  // Layout of ztts_synth_options_v1 (56 bytes on 64-bit)
  const buf = new ArrayBuffer(56)
  const dv = new DataView(buf)
  const keep: Uint8Array[] = []
  dv.setUint32(0, 56, true)
  dv.setUint32(4, opts.engine ? EngineKind[opts.engine] : 0, true)
  if (opts.locale) {
    const lb = Buffer.from(`${opts.locale}\0`)
    keep.push(lb)
    dv.setBigUint64(8, BigInt(ptr(lb)), true)
  }
  if (opts.style) {
    const sb = Buffer.from(`${opts.style}\0`)
    keep.push(sb)
    dv.setBigUint64(16, BigInt(ptr(sb)), true)
  }
  dv.setFloat32(24, opts.speed !== undefined && Number.isFinite(opts.speed) ? opts.speed : 0.0, true)
  dv.setFloat32(28, opts.pitchSemitones !== undefined && Number.isFinite(opts.pitchSemitones) ? opts.pitchSemitones : 0.0, true)
  dv.setUint32(32, opts.sampleRate ?? 0, true)
  dv.setUint32(36, 0, true)
  dv.setBigUint64(40, BigInt(opts.seed ?? 1), true)
  dv.setUint8(48, opts.applyFx === false ? 0 : 1)
  dv.setUint8(49, opts.strictMarkup ? 1 : 0)
  return { buf, keep }
}

const outPtr = new BigUint64Array(1)
const outLen = new BigUint64Array(1)
const outPtr2 = new BigUint64Array(1)
const outLen2 = new BigUint64Array(1)

export class Voice {
  #handle: number | bigint
  constructor(handle: number | bigint) {
    this.#handle = handle
  }
  #ensureOpen(): number | bigint {
    if (!this.#handle) throw new Error('zig-tts: Voice has been disposed')
    return this.#handle
  }
  get isDisposed(): boolean {
    return !this.#handle
  }
  get handle() {
    return this.#ensureOpen()
  }
  get id(): string {
    const rc = lib.symbols.ztts_voice_id_v1(this.#ensureOpen(), ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const str = len > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))) : ''
    if (p && len > 0) lib.symbols.ztts_bytes_free_v1(p, len)
    return str
  }
  get name(): string {
    const rc = lib.symbols.ztts_voice_name_v1(this.#ensureOpen(), ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const str = len > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))) : ''
    if (p && len > 0) lib.symbols.ztts_bytes_free_v1(p, len)
    return str
  }
  get locale(): 'en' | 'de' | 'fr' {
    const p = lib.symbols.ztts_voice_locale_v1(this.#ensureOpen())
    const loc = p ? new CString(p).toString() : 'en'
    return loc === 'de' || loc === 'fr' ? loc : 'en'
  }
  pack(): Uint8Array {
    const rc = lib.symbols.ztts_voice_pack_v1(this.#ensureOpen(), ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const copy = new Uint8Array(toArrayBuffer(p, 0, len)).slice()
    lib.symbols.ztts_bytes_free_v1(p, len)
    return copy
  }
  toJson(): string {
    const rc = lib.symbols.ztts_voice_to_json_v1(this.#ensureOpen(), ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const str = len > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))) : ''
    lib.symbols.ztts_bytes_free_v1(p, len)
    return str
  }
  similarityTo(other: Voice): number {
    return lib.symbols.ztts_voice_similarity_v1(this.#ensureOpen(), other.handle)
  }
  listStyles(): string[] {
    const h = this.#ensureOpen()
    const count = Number(lib.symbols.ztts_voice_style_count_v1(h))
    const out: string[] = []
    for (let i = 0; i < count; i++) {
      const rc = lib.symbols.ztts_voice_style_name_v1(h, i, ptr(outPtr), ptr(outLen))
      if (rc !== 0) throw new TtsError(rc, lastError())
      const p = Number(outPtr[0]!)
      const len = Number(outLen[0]!)
      if (p && len > 0) {
        out.push(new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))))
        lib.symbols.ztts_bytes_free_v1(p, len)
      }
    }
    return out
  }
  dispose(): void {
    if (this.#handle) {
      lib.symbols.ztts_voice_destroy_v1(this.#handle)
      this.#handle = 0
    }
  }
  [Symbol.dispose]() {
    this.dispose()
  }
}

export class SynthesizedAudio {
  #handle: number | bigint
  constructor(handle: number | bigint) {
    this.#handle = handle
  }
  #ensureOpen(): number | bigint {
    if (!this.#handle) throw new Error('zig-tts: SynthesizedAudio has been disposed')
    return this.#handle
  }
  get isDisposed(): boolean {
    return !this.#handle
  }
  get sampleRate(): number {
    return lib.symbols.ztts_audio_sample_rate_v1(this.#ensureOpen())
  }
  get lufs(): number {
    return lib.symbols.ztts_audio_lufs_v1(this.#ensureOpen())
  }
  get truePeakDb(): number {
    return lib.symbols.ztts_audio_true_peak_db_v1(this.#ensureOpen())
  }
  get rtf(): number {
    return lib.symbols.ztts_audio_rtf_v1(this.#ensureOpen())
  }
  get engine(): keyof typeof EngineKind {
    const code = lib.symbols.ztts_audio_engine_v1(this.#ensureOpen())
    return code === 1 ? 'kokoro' : code === 2 ? 'vits' : code === 3 ? 'formant' : 'auto'
  }
  get ipa(): string {
    const p = lib.symbols.ztts_audio_ipa_v1(this.#ensureOpen())
    return p ? new CString(p).toString() : ''
  }
  get durationSeconds(): number {
    lib.symbols.ztts_audio_samples_v1(this.#ensureOpen(), ptr(outLen))
    const sr = this.sampleRate
    return sr > 0 ? Number(outLen[0]!) / sr : 0
  }
  samples(): Float32Array {
    const p = lib.symbols.ztts_audio_samples_v1(this.#ensureOpen(), ptr(outLen))
    const len = Number(outLen[0]!)
    if (!p || len === 0) return new Float32Array(0)
    return new Float32Array(toArrayBuffer(p, 0, len * 4)).slice()
  }
  analyze(): AudioStats {
    return analyzePcm(this.samples(), this.sampleRate)
  }
  encode(format: AudioFormatName = 'wav'): Uint8Array {
    const rc = lib.symbols.ztts_audio_encode_v1(this.#ensureOpen(), Format[format], ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const copy = new Uint8Array(toArrayBuffer(p, 0, len)).slice()
    lib.symbols.ztts_bytes_free_v1(p, len)
    return copy
  }
  dispose(): void {
    if (this.#handle) {
      lib.symbols.ztts_audio_destroy_v1(this.#handle)
      this.#handle = 0
    }
  }
  [Symbol.dispose]() {
    this.dispose()
  }
}

export class TtsEngine {
  #handle: number | bigint
  private constructor(handle: number | bigint) {
    this.#handle = handle
  }
  #ensureOpen(): number | bigint {
    if (!this.#handle) throw new Error('zig-tts: TtsEngine has been disposed')
    return this.#handle
  }
  get isDisposed(): boolean {
    return !this.#handle
  }
  static create(opts?: EngineCreateOptions): TtsEngine {
    let optBuf: ArrayBuffer | null = null
    if (opts) {
      optBuf = new ArrayBuffer(12)
      const dv = new DataView(optBuf)
      dv.setUint32(0, 12, true)
      dv.setUint32(4, opts.threads ?? 2, true)
      dv.setUint8(8, opts.allowFallback === false ? 0 : 1)
    }
    const rc = lib.symbols.ztts_engine_create_v1(optBuf ? ptr(optBuf) : null, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new TtsEngine(outPtr[0]!)
  }
  listPresets(): string[] {
    return listPresets()
  }
  get hasKokoro(): boolean {
    return lib.symbols.ztts_engine_has_kokoro_v1(this.#ensureOpen())
  }
  get hasVits(): boolean {
    return lib.symbols.ztts_engine_has_vits_v1(this.#ensureOpen())
  }
  loadKokoroBytes(bytes: Uint8Array): void {
    if (bytes.length === 0) throw new TtsError(1, 'Empty model buffer')
    const rc = lib.symbols.ztts_engine_load_kokoro_bytes_v1(this.#ensureOpen(), ptr(bytes), bytes.length)
    if (rc !== 0) throw new TtsError(rc, lastError())
  }
  loadVitsBytes(bytes: Uint8Array): void {
    if (bytes.length === 0) throw new TtsError(1, 'Empty model buffer')
    const rc = lib.symbols.ztts_engine_load_vits_bytes_v1(this.#ensureOpen(), ptr(bytes), bytes.length)
    if (rc !== 0) throw new TtsError(rc, lastError())
  }
  findSimilar(voice: Voice, limit = 5): SimilarVoiceMatch[] {
    const selfId = voice.id
    const matches: SimilarVoiceMatch[] = []
    for (const pid of listPresets()) {
      if (pid.toLowerCase() === selfId.toLowerCase()) continue
      using cand = this.loadPreset(pid)
      matches.push({ id: cand.id, name: cand.name, cosineSimilarity: voice.similarityTo(cand) })
    }
    matches.sort((a, b) => b.cosineSimilarity - a.cosineSimilarity)
    return matches.slice(0, Math.max(1, limit))
  }
  addPronunciation(word: string, ipa: string, locale: 'en' | 'de' | 'fr' = 'en'): void {
    const rc = lib.symbols.ztts_engine_add_lexicon_v1(
      this.#ensureOpen(),
      Buffer.from(`${locale}\0`),
      Buffer.from(`${word}\0`),
      Buffer.from(`${ipa}\0`),
    )
    if (rc !== 0) throw new TtsError(rc, lastError())
  }
  loadLexiconJson(json: string | Record<string, unknown>, defaultLocale: 'en' | 'de' | 'fr' = 'en'): void {
    const raw = typeof json === 'string' ? json : JSON.stringify(json)
    const bytes = new TextEncoder().encode(raw)
    if (bytes.length === 0) throw new TtsError(1, 'Empty lexicon JSON')
    const rc = lib.symbols.ztts_engine_load_lexicon_json_v1(
      this.#ensureOpen(),
      ptr(bytes),
      bytes.length,
      Buffer.from(`${defaultLocale}\0`),
    )
    if (rc !== 0) throw new TtsError(rc, lastError())
  }
  loadPreset(id: string): Voice {
    const rc = lib.symbols.ztts_voice_load_preset_v1(this.#ensureOpen(), Buffer.from(`${id}\0`), ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  loadBytes(bytes: Uint8Array | string): Voice {
    const buf = typeof bytes === 'string' ? new TextEncoder().encode(bytes) : bytes
    if (buf.length === 0) throw new TtsError(1, 'Empty voice buffer')
    const rc = lib.symbols.ztts_voice_load_bytes_v1(this.#ensureOpen(), ptr(buf), buf.length, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  blend(name: string, entries: BlendEntry[], traits?: VoiceTraits): Voice {
    if (entries.length === 0 || entries.length > 16) throw new Error('zig-tts: blend requires 1..16 entries')
    // ztts_blend_entry_v1: 16 bytes (ptr voice_id, f32 weight, f32 prosody_weight)
    const entryBuf = new ArrayBuffer(entries.length * 16)
    const dv = new DataView(entryBuf)
    const keep: Uint8Array[] = []
    for (let i = 0; i < entries.length; i++) {
      const e = entries[i]!
      const idBuf = Buffer.from(`${e.voiceId}\0`)
      keep.push(idBuf)
      dv.setBigUint64(i * 16, BigInt(ptr(idBuf)), true)
      dv.setFloat32(i * 16 + 8, e.weight, true)
      dv.setFloat32(i * 16 + 12, e.prosodyWeight ?? -1.0, true)
    }

    let traitsBuf: ArrayBuffer | null = null
    if (traits) {
      // ztts_voice_traits_v1: 40 bytes
      traitsBuf = new ArrayBuffer(40)
      const tv = new DataView(traitsBuf)
      tv.setUint32(0, 40, true)
      tv.setFloat32(4, traits.age ?? 0, true)
      tv.setFloat32(8, traits.depth ?? 0, true)
      tv.setFloat32(12, traits.warmth ?? 0, true)
      tv.setFloat32(16, traits.rasp ?? 0, true)
      tv.setFloat32(20, traits.breathiness ?? 0, true)
      tv.setFloat32(24, traits.expressiveness ?? 1.0, true)
      tv.setFloat32(28, traits.speakingRate ?? 1.0, true)
      tv.setFloat32(32, traits.pitchSemitones ?? 0, true)
      tv.setFloat32(36, traits.formantShift ?? 1.0, true)
    }

    const rc = lib.symbols.ztts_voice_blend_v1(
      this.#ensureOpen(),
      Buffer.from(`${name}\0`),
      ptr(entryBuf),
      entries.length,
      traitsBuf ? ptr(traitsBuf) : null,
      ptr(outPtr),
    )
    void keep
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  cloneFromPcm(name: string, pcm: Float32Array, sampleRate: number, refineSteps = 15): Voice {
    if (pcm.length === 0) throw new TtsError(1, 'Empty PCM buffer')
    const rc = lib.symbols.ztts_voice_clone_pcm_v1(this.#ensureOpen(), Buffer.from(`${name}\0`), ptr(pcm), pcm.length, sampleRate, refineSteps, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  cloneFromAudioBytes(name: string, audioBytes: Uint8Array, refineSteps = 15): Voice {
    if (audioBytes.length === 0) throw new TtsError(1, 'Empty audio buffer')
    const rc = lib.symbols.ztts_voice_clone_bytes_v1(this.#ensureOpen(), Buffer.from(`${name}\0`), ptr(audioBytes), audioBytes.length, refineSteps, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  phonemize(text: string, locale: 'en' | 'de' | 'fr' = 'en'): string {
    if (text.length === 0) return ''
    const bytes = new TextEncoder().encode(text)
    const rc = lib.symbols.ztts_phonemize_v1(this.#ensureOpen(), ptr(bytes), bytes.length, Buffer.from(`${locale}\0`), ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const str = len > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(p, 0, len))) : ''
    lib.symbols.ztts_bytes_free_v1(p, len)
    return str
  }
  renderDialogue(script: DialogueScript): DialogueOutput {
    const jsonBytes = new TextEncoder().encode(JSON.stringify(script))
    const rc = lib.symbols.ztts_render_dialogue_v1(
      this.#ensureOpen(),
      ptr(jsonBytes),
      jsonBytes.length,
      ptr(outPtr),
      ptr(outLen),
      ptr(outPtr2),
      ptr(outLen2),
    )
    if (rc !== 0) throw new TtsError(rc, lastError())
    const wavPtr = Number(outPtr[0]!)
    const wavLen = Number(outLen[0]!)
    const vttPtr = Number(outPtr2[0]!)
    const vttLen = Number(outLen2[0]!)
    const wav = new Uint8Array(toArrayBuffer(wavPtr, 0, wavLen)).slice()
    const vtt = vttLen > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(vttPtr, 0, vttLen))) : ''
    lib.symbols.ztts_bytes_free_v1(wavPtr, wavLen)
    if (vttPtr && vttLen > 0) lib.symbols.ztts_bytes_free_v1(vttPtr, vttLen)
    return { wav, vtt }
  }
  renderDialogueSrt(script: DialogueScript): DialogueSrtOutput {
    const jsonBytes = new TextEncoder().encode(JSON.stringify(script))
    const rc = lib.symbols.ztts_render_dialogue_srt_v1(
      this.#ensureOpen(),
      ptr(jsonBytes),
      jsonBytes.length,
      ptr(outPtr),
      ptr(outLen),
      ptr(outPtr2),
      ptr(outLen2),
    )
    if (rc !== 0) throw new TtsError(rc, lastError())
    const wavPtr = Number(outPtr[0]!)
    const wavLen = Number(outLen[0]!)
    const srtPtr = Number(outPtr2[0]!)
    const srtLen = Number(outLen2[0]!)
    const wav = new Uint8Array(toArrayBuffer(wavPtr, 0, wavLen)).slice()
    const srt = srtLen > 0 ? new TextDecoder().decode(new Uint8Array(toArrayBuffer(srtPtr, 0, srtLen))) : ''
    lib.symbols.ztts_bytes_free_v1(wavPtr, wavLen)
    if (srtPtr && srtLen > 0) lib.symbols.ztts_bytes_free_v1(srtPtr, srtLen)
    return { wav, srt }
  }
  synthesize(voice: Voice, text: string, opts?: SynthOptions): SynthesizedAudio {
    const bytes = new TextEncoder().encode(text)
    if (bytes.length === 0) throw new TtsError(1, 'Empty input text')
    const encodedOpts = encodeSynthOptions(opts)
    const rc = lib.symbols.ztts_synthesize_v1(
      this.#ensureOpen(),
      voice.handle,
      ptr(bytes),
      bytes.length,
      encodedOpts ? ptr(encodedOpts.buf) : null,
      ptr(outPtr),
    )
    void encodedOpts?.keep
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new SynthesizedAudio(outPtr[0]!)
  }
  synthesizeStream(
    voice: Voice,
    text: string,
    onChunk: (chunk: StreamChunk) => boolean | void,
    opts?: SynthOptions,
  ): void {
    const bytes = new TextEncoder().encode(text)
    if (bytes.length === 0) throw new TtsError(1, 'Empty input text')
    const encodedOpts = encodeSynthOptions(opts)
    const cb = new JSCallback(
      (samplesPtr: number, sampleCount: number, sampleRate: number, clauseIdx: number, totalClauses: number) => {
        const samples = samplesPtr && sampleCount > 0
          ? new Float32Array(toArrayBuffer(samplesPtr, 0, Number(sampleCount) * 4)).slice()
          : new Float32Array(0)
        const res = onChunk({
          samples,
          sampleRate,
          clauseIndex: Number(clauseIdx),
          totalClauses: Number(totalClauses),
        })
        return res === false ? false : true
      },
      {
        args: [FFIType.ptr, FFIType.u64, FFIType.u32, FFIType.u64, FFIType.u64, FFIType.ptr],
        returns: FFIType.bool,
      },
    )
    try {
      const rc = lib.symbols.ztts_synthesize_stream_v1(
        this.#ensureOpen(),
        voice.handle,
        ptr(bytes),
        bytes.length,
        encodedOpts ? ptr(encodedOpts.buf) : null,
        cb.ptr,
        null,
      )
      void encodedOpts?.keep
      if (rc !== 0) throw new TtsError(rc, lastError())
    } finally {
      cb.close()
    }
  }
  dispose(): void {
    if (this.#handle) {
      lib.symbols.ztts_engine_destroy_v1(this.#handle)
      this.#handle = 0
    }
  }
  [Symbol.dispose]() {
    this.dispose()
  }
}
