/**
 * Bun FFI binding for `zig-tts` (`libzig-tts`).
 *
 * Looks up `zig-out/lib` first, then `prebuilt/<platform>/`, providing zero-copy voice creation,
 * blending, cloning, and speech synthesis with explicit `Symbol.dispose` (`using`) cleanup.
 */
import { existsSync } from 'node:fs'
import { arch, platform } from 'node:os'
import { join } from 'node:path'
import { CString, dlopen, FFIType, ptr, read, suffix, toArrayBuffer } from 'bun:ffi'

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
  ztts_engine_create_v1: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_engine_destroy_v1: { args: [FFIType.ptr], returns: FFIType.void },
  ztts_voice_load_preset_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_load_bytes_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_clone_pcm_v1: { args: [FFIType.ptr, FFIType.cstring, FFIType.ptr, FFIType.u64, FFIType.u32, FFIType.u32, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_pack_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_voice_destroy_v1: { args: [FFIType.ptr], returns: FFIType.void },
  ztts_synthesize_v1: { args: [FFIType.ptr, FFIType.ptr, FFIType.ptr, FFIType.u64, FFIType.ptr, FFIType.ptr], returns: FFIType.i32 },
  ztts_audio_samples_v1: { args: [FFIType.ptr, FFIType.ptr], returns: FFIType.ptr },
  ztts_audio_sample_rate_v1: { args: [FFIType.ptr], returns: FFIType.u32 },
  ztts_audio_ipa_v1: { args: [FFIType.ptr], returns: FFIType.ptr },
  ztts_audio_lufs_v1: { args: [FFIType.ptr], returns: FFIType.f32 },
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
} as const

export type AudioFormatName = keyof typeof Format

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

const outPtr = new BigUint64Array(1)
const outLen = new BigUint64Array(1)

export class Voice {
  #handle: number | bigint
  constructor(handle: number | bigint) {
    this.#handle = handle
  }
  get handle() {
    return this.#handle
  }
  pack(): Uint8Array {
    const rc = lib.symbols.ztts_voice_pack_v1(this.#handle, ptr(outPtr), ptr(outLen))
    if (rc !== 0) throw new TtsError(rc, lastError())
    const p = Number(outPtr[0]!)
    const len = Number(outLen[0]!)
    const copy = new Uint8Array(toArrayBuffer(p, 0, len)).slice()
    lib.symbols.ztts_bytes_free_v1(p, len)
    return copy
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
  get sampleRate(): number {
    return lib.symbols.ztts_audio_sample_rate_v1(this.#handle)
  }
  get lufs(): number {
    return lib.symbols.ztts_audio_lufs_v1(this.#handle)
  }
  get ipa(): string {
    const p = lib.symbols.ztts_audio_ipa_v1(this.#handle)
    return p ? new CString(p).toString() : ''
  }
  samples(): Float32Array {
    const p = lib.symbols.ztts_audio_samples_v1(this.#handle, ptr(outLen))
    const len = Number(outLen[0]!)
    if (!p || len === 0) return new Float32Array(0)
    return new Float32Array(toArrayBuffer(p, 0, len * 4)).slice()
  }
  encode(format: AudioFormatName = 'wav'): Uint8Array {
    const rc = lib.symbols.ztts_audio_encode_v1(this.#handle, Format[format], ptr(outPtr), ptr(outLen))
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
  static create(): TtsEngine {
    const rc = lib.symbols.ztts_engine_create_v1(null, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new TtsEngine(outPtr[0]!)
  }
  loadPreset(id: string): Voice {
    const rc = lib.symbols.ztts_voice_load_preset_v1(this.#handle, Buffer.from(`${id}\0`), ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  loadBytes(bytes: Uint8Array | string): Voice {
    const buf = typeof bytes === 'string' ? new TextEncoder().encode(bytes) : bytes
    const rc = lib.symbols.ztts_voice_load_bytes_v1(this.#handle, ptr(buf), buf.length, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  cloneFromPcm(name: string, pcm: Float32Array, sampleRate: number, refineSteps = 15): Voice {
    const rc = lib.symbols.ztts_voice_clone_pcm_v1(this.#handle, Buffer.from(`${name}\0`), ptr(pcm), pcm.length, sampleRate, refineSteps, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new Voice(outPtr[0]!)
  }
  synthesize(voice: Voice, text: string): SynthesizedAudio {
    const bytes = new TextEncoder().encode(text)
    const rc = lib.symbols.ztts_synthesize_v1(this.#handle, voice.handle, ptr(bytes), bytes.length, null, ptr(outPtr))
    if (rc !== 0) throw new TtsError(rc, lastError())
    return new SynthesizedAudio(outPtr[0]!)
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

void read
