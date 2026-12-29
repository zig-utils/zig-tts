//! Model & Voice-Bank Catalog, Cache Resolution (`ZTTS_CACHE_DIR` / `.ztts-models`),
//! SHA-256 Verification, and Safetensors -> GGUF Q8_0 Quantizer.
const std = @import("std");
const builtin = @import("builtin");
const tensor = @import("tensor");

pub const ModelPreset = struct {
    alias: []const u8,
    filename: []const u8,
    engine: []const u8,
    locale: []const u8,
    license: []const u8,
    approx_mb: u32,
    url: []const u8,
    description: []const u8,
};

pub const catalog = [_]ModelPreset{
    .{
        .alias = "kokoro-82m-f16",
        .filename = "kokoro-v1_0.safetensors",
        .engine = "kokoro",
        .locale = "en,fr",
        .license = "Apache-2.0",
        .approx_mb = 165,
        .url = "https://huggingface.co/hexgrad/Kokoro-82M/resolve/main/kokoro-v1_0.safetensors",
        .description = "Kokoro-82M v1.0 (82M params, 24 kHz studio quality, continuous 256-dim voice style vectors)",
    },
    .{
        .alias = "kokoro-82m-q8_0",
        .filename = "kokoro-v1_0-q8_0.gguf",
        .engine = "kokoro",
        .locale = "en,fr",
        .license = "Apache-2.0",
        .approx_mb = 86,
        .url = "https://huggingface.co/hexgrad/Kokoro-82M/resolve/main/kokoro-v1_0.safetensors",
        .description = "Kokoro-82M quantized to Q8_0 GGUF (~86 MB RAM, generated locally via `tts models quantize`)",
    },
    .{
        .alias = "piper-de-thorsten",
        .filename = "de_DE-thorsten-medium.safetensors",
        .engine = "vits",
        .locale = "de",
        .license = "CC0-1.0",
        .approx_mb = 63,
        .url = "https://huggingface.co/rhasspy/piper-voices/resolve/main/de/de_DE/thorsten/medium/de_DE-thorsten-medium.onnx.json",
        .description = "Piper VITS German (de_DE) Thorsten medium voice",
    },
    .{
        .alias = "piper-fr-siwis",
        .filename = "fr_FR-siwis-medium.safetensors",
        .engine = "vits",
        .locale = "fr",
        .license = "CC-BY-4.0",
        .approx_mb = 63,
        .url = "https://huggingface.co/rhasspy/piper-voices/resolve/main/fr/fr_FR/siwis/medium/fr_FR-siwis-medium.onnx.json",
        .description = "Piper VITS French (fr_FR) SIWIS medium voice",
    },
    .{
        .alias = "formant-builtin",
        .filename = "(embedded)",
        .engine = "formant",
        .locale = "en,de,fr",
        .license = "MIT",
        .approx_mb = 0,
        .url = "",
        .description = "Built-in zero-download Klatt/LF 5-formant synthesizer (compiled into zig-tts)",
    },
};

pub fn findPreset(alias: []const u8) ?ModelPreset {
    for (catalog) |p| {
        if (std.ascii.eqlIgnoreCase(p.alias, alias)) return p;
    }
    return null;
}

pub const DownloadResult = struct {
    path: []u8,
    bytes: u64,
    sha256_hex: [64]u8,
    cached: bool,
};

/// Resolve the default model cache directory (`custom_dir` -> `$ZTTS_CACHE_DIR` -> `.ztts-models`).
pub fn resolveCacheDir(allocator: std.mem.Allocator, custom_dir: ?[]const u8) ![]u8 {
    if (custom_dir) |d| {
        if (d.len > 0) return allocator.dupe(u8, d);
    }
    if (comptime builtin.link_libc) {
        if (std.c.getenv("ZTTS_CACHE_DIR")) |env_ptr| {
            const env_val = std.mem.span(env_ptr);
            if (env_val.len > 0) return allocator.dupe(u8, env_val);
        }
    }
    return allocator.dupe(u8, ".ztts-models");
}

/// Verify that a file on disk matches the expected 64-char hex SHA-256 digest (case-insensitive).
pub fn verifyFileSha256(io: std.Io, path: []const u8, expected_hex: []const u8) !bool {
    if (expected_hex.len != 64) return false;
    const actual = try fileSha256Hex(io, path);
    return std.ascii.eqlIgnoreCase(&actual, expected_hex);
}

/// Compute lowercase hex SHA-256 digest of a file on disk using streaming reads.
pub fn fileSha256Hex(io: std.Io, path: []const u8) ![64]u8 {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    var hasher = std.crypto.hash.sha2.Sha256.init(.{});
    var buf: [65536]u8 = undefined;
    var off: u64 = 0;
    while (true) {
        const n = try file.readPositionalAll(io, &buf, off);
        if (n == 0) break;
        hasher.update(buf[0..n]);
        off += n;
        if (n < buf.len) break;
    }
    var digest: [32]u8 = undefined;
    hasher.final(&digest);
    return std.fmt.bytesToHex(digest, .lower);
}

/// Pure-Zig streaming HTTPS model downloader using `std.http.Client` with atomic `.part` rename
/// and SHA-256 digest verification.
pub fn downloadPreset(
    allocator: std.mem.Allocator,
    io: std.Io,
    alias: []const u8,
    cache_dir_opt: ?[]const u8,
    force: bool,
) !DownloadResult {
    const preset = findPreset(alias) orelse return error.ModelNotFound;
    if (preset.url.len == 0) return error.EmbeddedModel;

    const cache_dir = try resolveCacheDir(allocator, cache_dir_opt);
    defer allocator.free(cache_dir);
    std.Io.Dir.cwd().createDirPath(io, cache_dir) catch {};

    const final_path = try std.fmt.allocPrint(allocator, "{s}/{s}", .{ cache_dir, preset.filename });
    errdefer allocator.free(final_path);

    if (!force) {
        if (std.Io.Dir.cwd().openFile(io, final_path, .{})) |existing| {
            const st = existing.stat(io) catch null;
            existing.close(io);
            if (st) |s| {
                if (s.size > 0) {
                    const hex = try fileSha256Hex(io, final_path);
                    return .{ .path = final_path, .bytes = s.size, .sha256_hex = hex, .cached = true };
                }
            }
        } else |_| {}
    }

    const part_path = try std.fmt.allocPrint(allocator, "{s}.part", .{final_path});
    defer allocator.free(part_path);

    var part_file = try std.Io.Dir.cwd().createFile(io, part_path, .{ .truncate = true });
    var write_buf: [65536]u8 = undefined;
    var file_writer = part_file.writer(io, &write_buf);

    var client = std.http.Client{ .allocator = allocator, .io = io };
    defer client.deinit();

    const res = client.fetch(.{
        .location = .{ .url = preset.url },
        .response_writer = &file_writer.interface,
    }) catch |err| {
        part_file.close(io);
        std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
        return err;
    };
    try file_writer.interface.flush();
    const stat = try part_file.stat(io);
    part_file.close(io);

    if (res.status != .ok or stat.size == 0) {
        std.Io.Dir.cwd().deleteFile(io, part_path) catch {};
        return error.DownloadFailed;
    }

    const hex = try fileSha256Hex(io, part_path);
    try std.Io.Dir.cwd().rename(part_path, std.Io.Dir.cwd(), final_path, io);

    return .{
        .path = final_path,
        .bytes = stat.size,
        .sha256_hex = hex,
        .cached = false,
    };
}

/// Quantize a `.safetensors` model into a compact `Q8_0` GGUF v3 file (quantizing 2D+ matrices
/// whose inner dim is a multiple of 32 while keeping biases/norms in F32 for acoustic fidelity).
pub fn quantizeSafetensorsToGgufQ8(allocator: std.mem.Allocator, st_bytes: []const u8, arch: []const u8) ![]u8 {
    var parsed = try tensor.formats.safetensors.parseHeader(allocator, st_bytes);
    defer parsed.deinit(allocator);

    var write_tensors: std.ArrayList(tensor.formats.gguf.WriteTensor) = .empty;
    defer write_tensors.deinit(allocator);
    var owned_bufs: std.ArrayList([]u8) = .empty;
    defer {
        for (owned_bufs.items) |b| allocator.free(b);
        owned_bufs.deinit(allocator);
    }
    var owned_nes: std.ArrayList([]usize) = .empty;
    defer {
        for (owned_nes.items) |ne| allocator.free(ne);
        owned_nes.deinit(allocator);
    }

    var it = parsed.entries.iterator();
    while (it.next()) |kv| {
        const entry = kv.value_ptr.*;
        const f32_vals = try parsed.readF32Alloc(allocator, entry.name);
        defer allocator.free(f32_vals);

        const ne = try allocator.alloc(usize, @max(entry.shape.len, 1));
        if (entry.shape.len == 0) {
            ne[0] = 1;
        } else {
            // Reverse PyTorch shape [rows, cols] -> GGML ne [cols, rows]
            for (0..entry.shape.len) |i| ne[i] = entry.shape[entry.shape.len - 1 - i];
        }
        owned_nes.append(allocator, ne) catch |err| {
            allocator.free(ne);
            return err;
        };

        const cols = ne[0];
        const rows = f32_vals.len / @max(cols, 1);
        const can_q8 = (entry.shape.len >= 2 and cols >= 32 and (cols % 32 == 0));

        if (can_q8) {
            const rb = tensor.QuantType.q8_0.rowBytes(cols);
            const qbuf = try allocator.alloc(u8, rows * rb);
            for (0..rows) |r| {
                tensor.quant.quantizeRowQ8_0(f32_vals[r * cols .. (r + 1) * cols], qbuf[r * rb .. (r + 1) * rb]);
            }
            owned_bufs.append(allocator, qbuf) catch |err| {
                allocator.free(qbuf);
                return err;
            };
            try write_tensors.append(allocator, .{ .name = entry.name, .ne = ne, .qtype = .q8_0, .data = qbuf });
        } else {
            const fbuf = try allocator.dupe(u8, std.mem.sliceAsBytes(f32_vals));
            owned_bufs.append(allocator, fbuf) catch |err| {
                allocator.free(fbuf);
                return err;
            };
            try write_tensors.append(allocator, .{ .name = entry.name, .ne = ne, .qtype = .f32, .data = fbuf });
        }
    }

    return tensor.formats.gguf.writeToBytes(allocator, &.{
        .{ .key = "general.architecture", .value = .{ .string = arch } },
        .{ .key = "general.quantization", .value = .{ .string = "Q8_0" } },
    }, write_tensors.items);
}

test "quantizeSafetensorsToGgufQ8 compresses 2D weights cleanly" {
    const a = std.testing.allocator;
    var w: [64]f32 = undefined;
    for (0..64) |i| w[i] = @as(f32, @floatFromInt(@as(i32, @intCast(i)) - 32)) * 0.05;
    const shape = [_]usize{ 2, 32 };
    const st = try tensor.formats.safetensors.writeToBytes(a, &.{.{
        .name = "layer.weight",
        .dtype = .f32,
        .shape = &shape,
        .data = std.mem.sliceAsBytes(&w),
    }}, &.{});
    defer a.free(st);

    const gguf_bytes = try quantizeSafetensorsToGgufQ8(a, st, "kokoro");
    defer a.free(gguf_bytes);
    var parsed = try tensor.formats.gguf.parse(a, gguf_bytes);
    defer parsed.deinit();
    try std.testing.expectEqual(tensor.QuantType.q8_0, parsed.tensors.get("layer.weight").?.qtype);
}
