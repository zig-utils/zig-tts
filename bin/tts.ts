#!/usr/bin/env bun
import { existsSync } from 'node:fs'
import { arch, platform } from 'node:os'
import { join } from 'node:path'
import process from 'node:process'

function platformSlug(): string | null {
  const map: Record<string, string> = {
    'darwin-arm64': 'darwin-arm64',
    'darwin-x64': 'darwin-x64',
    'linux-arm64': 'linux-arm64',
    'linux-x64': 'linux-x64',
    'win32-x64': 'windows-x64',
    'win32-arm64': 'windows-arm64',
    'freebsd-x64': 'freebsd-x64',
  }
  return map[`${platform()}-${arch()}`] ?? null
}

const binName = platform() === 'win32' ? 'tts.exe' : 'tts'
const root = join(import.meta.dir, '..')
const slug = platformSlug()
const candidates = [
  join(root, 'zig-out', 'bin', binName),
  ...(slug ? [join(root, 'prebuilt', slug, binName)] : []),
]

const bin = candidates.find(p => existsSync(p))
if (!bin) {
  console.error(`zig-tts: no native \`${binName}\` binary found for ${platform()}-${arch()}. Run \`zig build -Doptimize=fast\`.`)
  process.exit(1)
}

const proc = Bun.spawn([bin, ...process.argv.slice(2)], {
  stdin: 'inherit',
  stdout: 'inherit',
  stderr: 'inherit',
})
for (const sig of ['SIGINT', 'SIGTERM'] as const) {
  process.on(sig, () => proc.kill(sig))
}
process.exit(await proc.exited)
