//! Portable `.voice.json` recipe parser/serializer and integrity-checked binary `.zvoice`
//! container (`ZVCE` magic + SHA-256 payload digest + aligned chunks `META`, `STYL`, `VITS`, `LEXI`).
const std = @import("std");
const voice_mod = @import("Voice.zig");
const vocab = @import("../g2p/vocab.zig");

pub const Voice = voice_mod.Voice;
pub const ZVCE_MAGIC = "ZVCE".*;
pub const max_pack_bytes: usize = 16 * 1024 * 1024;
pub const header_size: usize = 64;
pub const dir_entry_size: usize = 24;

pub fn isZvoice(bytes: []const u8) bool {
    return bytes.len >= header_size and std.mem.eql(u8, bytes[0..4], &ZVCE_MAGIC);
}

/// Auto-detect `.zvoice` binary pack or `.voice.json` recipe.
pub fn loadFromBytes(allocator: std.mem.Allocator, bytes: []const u8) !Voice {
    if (bytes.len == 0 or bytes.len > max_pack_bytes) return error.InvalidVoice;
    if (isZvoice(bytes)) return parseZvoice(allocator, bytes);
    return parseVoiceJson(allocator, bytes);
}

pub fn parseVoiceJson(allocator: std.mem.Allocator, json_bytes: []const u8) !Voice {
    const parsed = std.json.parseFromSlice(std.json.Value, allocator, json_bytes, .{}) catch return error.InvalidVoice;
    defer parsed.deinit();
    if (parsed.value != .object) return error.InvalidVoice;
    const obj = parsed.value.object;

    const id_s = getStr(obj, "id") orelse "custom.voice";
    const name_s = getStr(obj, "name") orelse id_s;
    const desc_s = getStr(obj, "description") orelse "";

    var v = Voice{
        .id = try allocator.dupe(u8, id_s),
        .name = try allocator.dupe(u8, name_s),
        .description = try allocator.dupe(u8, desc_s),
        .locale = vocab.Locale.parse(getStr(obj, "locale") orelse "en"),
        .engine = voice_mod.EnginePreference.parse(getStr(obj, "engine") orelse "auto"),
        .fallback_engine = voice_mod.EnginePreference.parse(getStr(obj, "fallback_engine") orelse "formant"),
    };
    errdefer v.deinit(allocator);

    if (getStr(obj, "vits_model")) |vm| v.vits_model = try allocator.dupe(u8, vm);
    if (getInt(obj, "vits_speaker_id")) |sid| v.vits_speaker_id = @intCast(@max(0, sid));
    if (getBool(obj, "cloned")) |c| v.cloned = c;

    // Identity (blends + traits)
    if (obj.get("identity")) |id_val| {
        if (id_val == .object) {
            const id_obj = id_val.object;
            if (getStr(id_obj, "interpolation")) |im| {
                v.interpolation = if (std.mem.eql(u8, im, "linear")) .linear else .slerp;
            }
            if (id_obj.get("blend")) |bv| {
                if (bv == .array and bv.array.items.len <= 16) {
                    var list: std.ArrayList(voice_mod.BlendComponent) = .empty;
                    errdefer {
                        for (list.items) |item| allocator.free(@constCast(item.voice_id));
                        list.deinit(allocator);
                    }
                    for (bv.array.items) |item| {
                        if (item != .object) continue;
                        const vid = getStr(item.object, "voice") orelse continue;
                        const w = std.math.clamp(getFloat(item.object, "weight") orelse 1.0, 0.0, 100.0);
                        const pw = std.math.clamp(getFloat(item.object, "prosody_weight") orelse -1.0, -1.0, 100.0);
                        try list.append(allocator, .{
                            .voice_id = try allocator.dupe(u8, vid),
                            .weight = w,
                            .prosody_weight = pw,
                        });
                    }
                    v.blends = try list.toOwnedSlice(allocator);
                }
            }
            if (id_obj.get("traits")) |tv| {
                if (tv == .object) {
                    const t = tv.object;
                    if (getFloat(t, "age")) |x| v.traits.age = std.math.clamp(x, -1.0, 1.0);
                    if (getFloat(t, "depth")) |x| v.traits.depth = std.math.clamp(x, -1.0, 1.0);
                    if (getFloat(t, "warmth")) |x| v.traits.warmth = std.math.clamp(x, -1.0, 1.0);
                    if (getFloat(t, "rasp")) |x| v.traits.rasp = std.math.clamp(x, 0.0, 1.0);
                    if (getFloat(t, "breathiness")) |x| v.traits.breathiness = std.math.clamp(x, 0.0, 1.0);
                    if (getFloat(t, "expressiveness")) |x| v.traits.expressiveness = std.math.clamp(x, 0.0, 2.5);
                }
            }
        }
    }

    // Prosody
    if (obj.get("prosody")) |pv| {
        if (pv == .object) {
            const p = pv.object;
            if (getFloat(p, "speaking_rate")) |x| v.prosody.speaking_rate = std.math.clamp(x, 0.4, 2.5);
            if (getFloat(p, "pitch_semitones")) |x| v.prosody.pitch_semitones = std.math.clamp(x, -12.0, 12.0);
            if (getFloat(p, "formant_shift")) |x| v.prosody.formant_shift = std.math.clamp(x, 0.65, 1.55);
            if (getFloat(p, "pause_scale")) |x| v.prosody.pause_scale = std.math.clamp(x, 0.25, 4.0);
        }
    }

    // Formant fallback
    if (obj.get("formant")) |fv| {
        if (fv == .object) {
            if (getFloat(fv.object, "base_f0_hz")) |x| v.formant.base_f0_hz = std.math.clamp(x, 45.0, 450.0);
            if (getFloat(fv.object, "open_quotient")) |x| v.formant.open_quotient = std.math.clamp(x, 0.30, 0.90);
        }
    }

    // FX chain
    if (obj.get("fx")) |fxv| {
        if (fxv == .object) {
            const fx = fxv.object;
            if (getBool(fx, "enabled")) |x| v.fx.enabled = x;
            if (getFloat(fx, "high_pass_hz")) |x| v.fx.high_pass_hz = std.math.clamp(x, 0.0, 2000.0);
            if (getFloat(fx, "loudness_lufs")) |x| v.fx.loudness_lufs = std.math.clamp(x, -40.0, -6.0);
            if (getFloat(fx, "true_peak_db")) |x| v.fx.true_peak_db = std.math.clamp(x, -12.0, 0.0);
            if (getBool(fx, "trim_silence")) |x| v.fx.trim_silence = x;

            if (fx.get("eq")) |eqv| {
                if (eqv == .array) {
                    var cnt: usize = 0;
                    for (eqv.array.items) |band| {
                        if (cnt >= v.fx.eq_bands.len or band != .object) break;
                        const bo = band.object;
                        const ft_s = getStr(bo, "type") orelse "peak";
                        v.fx.eq_bands[cnt] = .{
                            .filter_type = if (std.mem.eql(u8, ft_s, "low_shelf")) .low_shelf else if (std.mem.eql(u8, ft_s, "high_shelf")) .high_shelf else if (std.mem.eql(u8, ft_s, "high_pass")) .high_pass else if (std.mem.eql(u8, ft_s, "low_pass")) .low_pass else .peak,
                            .freq_hz = std.math.clamp(getFloat(bo, "freq_hz") orelse 1000.0, 20.0, 20000.0),
                            .gain_db = std.math.clamp(getFloat(bo, "gain_db") orelse 0.0, -24.0, 24.0),
                            .q = std.math.clamp(getFloat(bo, "q") orelse 0.707, 0.1, 20.0),
                        };
                        cnt += 1;
                    }
                    v.fx.eq_count = cnt;
                }
            }
            if (fx.get("deesser")) |dv| {
                if (dv == .object) {
                    if (getBool(dv.object, "enabled")) |x| v.fx.deesser_enabled = x;
                    if (getFloat(dv.object, "freq_hz")) |x| v.fx.deesser_freq_hz = std.math.clamp(x, 2000.0, 12000.0);
                    if (getFloat(dv.object, "threshold_db")) |x| v.fx.deesser_threshold_db = std.math.clamp(x, -60.0, 0.0);
                }
            }
            if (fx.get("compressor")) |cv| {
                if (cv == .object) {
                    if (getBool(cv.object, "enabled")) |x| v.fx.compressor_enabled = x;
                    if (getFloat(cv.object, "threshold_db")) |x| v.fx.compressor_threshold_db = std.math.clamp(x, -60.0, 0.0);
                    if (getFloat(cv.object, "ratio")) |x| v.fx.compressor_ratio = std.math.clamp(x, 1.0, 20.0);
                    if (getFloat(cv.object, "attack_ms")) |x| v.fx.compressor_attack_ms = std.math.clamp(x, 0.1, 250.0);
                    if (getFloat(cv.object, "release_ms")) |x| v.fx.compressor_release_ms = std.math.clamp(x, 5.0, 2000.0);
                }
            }
            if (fx.get("saturation")) |sv| {
                if (sv == .object) {
                    const ms = getStr(sv.object, "mode") orelse "none";
                    v.fx.saturation_mode = if (std.mem.eql(u8, ms, "tape")) .tape else if (std.mem.eql(u8, ms, "tube")) .tube else .none;
                    if (getFloat(sv.object, "drive")) |x| v.fx.saturation_drive = std.math.clamp(x, 0.0, 1.0);
                }
            }
            if (fx.get("reverb")) |rv| {
                if (rv == .object) {
                    if (getStr(rv.object, "preset")) |ps| v.fx.reverb_preset = voice_mod.ReverbPresetKind.parse(ps);
                    if (getFloat(rv.object, "wet")) |x| v.fx.reverb_wet = std.math.clamp(x, 0.0, 1.0);
                    if (getInt(rv.object, "predelay_ms")) |x| v.fx.reverb_predelay_ms = @intCast(std.math.clamp(x, 0, 200));
                }
            }
            if (fx.get("divine_layer")) |dlv| {
                if (dlv == .object) {
                    if (getBool(dlv.object, "enabled")) |x| v.fx.divine_enabled = x;
                    if (getFloat(dlv.object, "sub_octave_db")) |x| v.fx.divine_sub_db = std.math.clamp(x, -40.0, -6.0);
                    if (getFloat(dlv.object, "chorus_wet")) |x| v.fx.divine_chorus_wet = std.math.clamp(x, 0.0, 0.5);
                }
            }
        }
    }

    // Named delivery styles
    if (obj.get("styles")) |stv| {
        if (stv == .object) {
            var list: std.ArrayList(voice_mod.StyleOverride) = .empty;
            errdefer {
                for (list.items) |item| allocator.free(@constCast(item.name));
                list.deinit(allocator);
            }
            var it = stv.object.iterator();
            while (it.next()) |kv| {
                if (kv.value_ptr.* != .object) continue;
                const so = kv.value_ptr.object;
                try list.append(allocator, .{
                    .name = try allocator.dupe(u8, kv.key_ptr.*),
                    .speaking_rate = if (getFloat(so, "speaking_rate")) |x| std.math.clamp(x, 0.4, 2.5) else null,
                    .pitch_semitones = if (getFloat(so, "pitch_semitones")) |x| std.math.clamp(x, -12.0, 12.0) else null,
                    .expressiveness = if (getFloat(so, "expressiveness")) |x| std.math.clamp(x, 0.0, 2.5) else null,
                    .reverb_wet = if (getFloat(so, "reverb_wet")) |x| std.math.clamp(x, 0.0, 1.0) else null,
                });
            }
            v.styles = try list.toOwnedSlice(allocator);
        }
    }

    return v;
}

/// Serialize a `Voice` recipe back to canonical `.voice.json`.
pub fn writeVoiceJson(allocator: std.mem.Allocator, v: *const Voice) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    try out.appendSlice(allocator, "{\n  \"schema\": \"zig-tts/voice/v1\",\n  \"id\": ");
    try appendJsonStr(&out, allocator, v.id);
    try out.appendSlice(allocator, ",\n  \"name\": ");
    try appendJsonStr(&out, allocator, v.name);
    try out.appendSlice(allocator, ",\n  \"description\": ");
    try appendJsonStr(&out, allocator, v.description);
    var num_buf: [512]u8 = undefined;
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, ",\n  \"locale\": \"{s}\",\n  \"engine\": \"{s}\",\n  \"fallback_engine\": \"{s}\",\n  \"vits_speaker_id\": {d},\n  \"cloned\": {},", .{
        v.locale.code(),
        @tagName(v.engine),
        @tagName(v.fallback_engine),
        v.vits_speaker_id,
        v.cloned,
    }));
    if (v.vits_model) |vm| {
        try out.appendSlice(allocator, "\n  \"vits_model\": ");
        try appendJsonStr(&out, allocator, vm);
        try out.append(allocator, ',');
    }
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "\n  \"identity\": {{\n    \"interpolation\": \"{s}\",\n    \"blend\": [", .{
        @tagName(v.interpolation),
    }));
    for (v.blends, 0..) |b, i| {
        if (i > 0) try out.append(allocator, ',');
        try out.appendSlice(allocator, "{\"voice\":");
        try appendJsonStr(&out, allocator, b.voice_id);
        if (b.prosody_weight >= 0.0) {
            try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, ",\"weight\":{d:.4},\"prosody_weight\":{d:.4}}}", .{ b.weight, b.prosody_weight }));
        } else {
            try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, ",\"weight\":{d:.4}}}", .{b.weight}));
        }
    }
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "],\n    \"traits\": {{\"age\":{d:.3},\"depth\":{d:.3},\"warmth\":{d:.3},\"rasp\":{d:.3},\"breathiness\":{d:.3},\"expressiveness\":{d:.3}}}\n  }},\n", .{
        v.traits.age, v.traits.depth, v.traits.warmth, v.traits.rasp, v.traits.breathiness, v.traits.expressiveness,
    }));
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "  \"prosody\": {{\"speaking_rate\":{d:.3},\"pitch_semitones\":{d:.3},\"formant_shift\":{d:.3},\"pause_scale\":{d:.3}}},\n", .{
        v.prosody.speaking_rate, v.prosody.pitch_semitones, v.prosody.formant_shift, v.prosody.pause_scale,
    }));
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "  \"formant\": {{\"base_f0_hz\":{d:.2},\"open_quotient\":{d:.3}}},\n", .{
        v.formant.base_f0_hz, v.formant.open_quotient,
    }));

    // Full lossless FX chain serialization
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "  \"fx\": {{\"enabled\":{},\"high_pass_hz\":{d:.1},\"trim_silence\":{},\"eq\":[", .{
        v.fx.enabled,
        v.fx.high_pass_hz,
        v.fx.trim_silence,
    }));
    const eq_n = @min(v.fx.eq_count, v.fx.eq_bands.len);
    for (0..eq_n) |i| {
        const b = v.fx.eq_bands[i];
        if (i > 0) try out.append(allocator, ',');
        try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "{{\"type\":\"{s}\",\"freq_hz\":{d:.1},\"gain_db\":{d:.2},\"q\":{d:.3}}}", .{
            @tagName(b.filter_type),
            b.freq_hz,
            b.gain_db,
            b.q,
        }));
    }
    try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "],\"deesser\":{{\"enabled\":{},\"freq_hz\":{d:.1},\"threshold_db\":{d:.1}}},\"compressor\":{{\"enabled\":{},\"threshold_db\":{d:.1},\"ratio\":{d:.2},\"attack_ms\":{d:.1},\"release_ms\":{d:.1}}},\"saturation\":{{\"mode\":\"{s}\",\"drive\":{d:.3}}},\"reverb\":{{\"preset\":\"{s}\",\"wet\":{d:.3},\"predelay_ms\":{d}}},\"divine_layer\":{{\"enabled\":{},\"sub_octave_db\":{d:.1},\"chorus_wet\":{d:.3}}},\"loudness_lufs\":{d:.1},\"true_peak_db\":{d:.1}}}", .{
        v.fx.deesser_enabled,
        v.fx.deesser_freq_hz,
        v.fx.deesser_threshold_db,
        v.fx.compressor_enabled,
        v.fx.compressor_threshold_db,
        v.fx.compressor_ratio,
        v.fx.compressor_attack_ms,
        v.fx.compressor_release_ms,
        @tagName(v.fx.saturation_mode),
        v.fx.saturation_drive,
        @tagName(v.fx.reverb_preset),
        v.fx.reverb_wet,
        v.fx.reverb_predelay_ms,
        v.fx.divine_enabled,
        v.fx.divine_sub_db,
        v.fx.divine_chorus_wet,
        v.fx.loudness_lufs,
        v.fx.true_peak_db,
    }));

    if (v.styles.len > 0) {
        try out.appendSlice(allocator, ",\n  \"styles\": {");
        for (v.styles, 0..) |st, i| {
            if (i > 0) try out.append(allocator, ',');
            try appendJsonStr(&out, allocator, st.name);
            try out.appendSlice(allocator, ":{");
            var first_f = true;
            if (st.speaking_rate) |x| {
                try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "\"speaking_rate\":{d:.3}", .{x}));
                first_f = false;
            }
            if (st.pitch_semitones) |x| {
                if (!first_f) try out.append(allocator, ',');
                try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "\"pitch_semitones\":{d:.3}", .{x}));
                first_f = false;
            }
            if (st.expressiveness) |x| {
                if (!first_f) try out.append(allocator, ',');
                try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "\"expressiveness\":{d:.3}", .{x}));
                first_f = false;
            }
            if (st.reverb_wet) |x| {
                if (!first_f) try out.append(allocator, ',');
                try out.appendSlice(allocator, try std.fmt.bufPrint(&num_buf, "\"reverb_wet\":{d:.3}", .{x}));
            }
            try out.append(allocator, '}');
        }
        try out.append(allocator, '}');
    }
    try out.appendSlice(allocator, "\n}\n");
    return out.toOwnedSlice(allocator);
}

/// Pack a `Voice` (JSON metadata + optional Kokoro style vector + optional VITS embed + optional lexicon)
/// into an integrity-checked `.zvoice` binary container.
pub fn writeZvoice(allocator: std.mem.Allocator, v: *const Voice) ![]u8 {
    const meta_json = try writeVoiceJson(allocator, v);
    defer allocator.free(meta_json);

    const ChunkSpec = struct { tag: [4]u8, data: []const u8 };
    var chunks_buf: [4]ChunkSpec = undefined;
    var n_chunks: usize = 0;

    chunks_buf[n_chunks] = .{ .tag = "META".*, .data = meta_json };
    n_chunks += 1;

    var styl_bytes: []u8 = &.{};
    defer if (styl_bytes.len > 0) allocator.free(styl_bytes);
    if (v.style_rows > 0 and v.style_vector.len >= v.style_rows * voice_mod.style_dim) {
        const count = v.style_rows * voice_mod.style_dim;
        styl_bytes = try allocator.alloc(u8, 4 + count * 4);
        std.mem.writeInt(u16, styl_bytes[0..2], @intCast(v.style_rows), .little);
        std.mem.writeInt(u16, styl_bytes[2..4], voice_mod.style_dim, .little);
        for (0..count) |i| {
            std.mem.writeInt(u32, styl_bytes[4 + i * 4 ..][0..4], @bitCast(v.style_vector[i]), .little);
        }
        chunks_buf[n_chunks] = .{ .tag = "STYL".*, .data = styl_bytes };
        n_chunks += 1;
    }

    var vits_bytes: []u8 = &.{};
    defer if (vits_bytes.len > 0) allocator.free(vits_bytes);
    if (v.vits_embed.len > 0 and v.vits_embed.len <= 4096) {
        vits_bytes = try allocator.alloc(u8, 4 + v.vits_embed.len * 4);
        std.mem.writeInt(u32, vits_bytes[0..4], @intCast(v.vits_embed.len), .little);
        for (v.vits_embed, 0..) |val, i| {
            std.mem.writeInt(u32, vits_bytes[4 + i * 4 ..][0..4], @bitCast(val), .little);
        }
        chunks_buf[n_chunks] = .{ .tag = "VITS".*, .data = vits_bytes };
        n_chunks += 1;
    }

    if (v.lexicon_json) |lex| {
        chunks_buf[n_chunks] = .{ .tag = "LEXI".*, .data = lex };
        n_chunks += 1;
    }

    var offset: usize = std.mem.alignForward(usize, header_size + n_chunks * dir_entry_size, 16);
    var offsets: [4]usize = undefined;
    for (0..n_chunks) |i| {
        offsets[i] = offset;
        offset = std.mem.alignForward(usize, offset + chunks_buf[i].data.len, 16);
    }

    const out = try allocator.alloc(u8, offset);
    @memset(out, 0);
    @memcpy(out[0..4], &ZVCE_MAGIC);
    std.mem.writeInt(u16, out[4..6], 1, .little);
    const flags: u16 = (if (styl_bytes.len > 0) @as(u16, 1) else 0) |
        (if (vits_bytes.len > 0) @as(u16, 2) else 0) |
        (if (v.lexicon_json != null) @as(u16, 4) else 0);
    std.mem.writeInt(u16, out[6..8], flags, .little);
    std.mem.writeInt(u32, out[8..12], @intCast(n_chunks), .little);

    // Deterministic UUID from voice id
    var uuid_hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(v.id, &uuid_hash, .{});
    @memcpy(out[16..32], uuid_hash[0..16]);

    // Directory
    for (0..n_chunks) |i| {
        const d = out[header_size + i * dir_entry_size ..][0..dir_entry_size];
        @memcpy(d[0..4], &chunks_buf[i].tag);
        std.mem.writeInt(u32, d[4..8], 0, .little);
        std.mem.writeInt(u64, d[8..16], offsets[i], .little);
        std.mem.writeInt(u64, d[16..24], chunks_buf[i].data.len, .little);
        @memcpy(out[offsets[i] .. offsets[i] + chunks_buf[i].data.len], chunks_buf[i].data);
    }

    // SHA-256 of bytes 64..EOF
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(out[header_size..], &digest, .{});
    @memcpy(out[32..64], &digest);
    return out;
}

pub fn parseZvoice(allocator: std.mem.Allocator, bytes: []const u8) !Voice {
    if (!isZvoice(bytes) or bytes.len > max_pack_bytes) return error.InvalidVoice;
    const ver = std.mem.readInt(u16, bytes[4..6], .little);
    if (ver != 1) return error.UnsupportedFormat;
    const chunk_count = std.mem.readInt(u32, bytes[8..12], .little);
    if (chunk_count == 0 or chunk_count > 16) return error.InvalidVoice;
    if (header_size + @as(usize, chunk_count) * dir_entry_size > bytes.len) return error.InvalidVoice;

    // Verify SHA-256 integrity
    var actual: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes[header_size..], &actual, .{});
    if (!std.mem.eql(u8, &actual, bytes[32..64])) return error.CorruptVoicePack;

    var meta_slice: ?[]const u8 = null;
    var styl_slice: ?[]const u8 = null;
    var vits_slice: ?[]const u8 = null;
    var lexi_slice: ?[]const u8 = null;

    for (0..chunk_count) |i| {
        const d = bytes[header_size + i * dir_entry_size ..][0..dir_entry_size];
        const tag = d[0..4];
        const off_u64 = std.mem.readInt(u64, d[8..16], .little);
        const len_u64 = std.mem.readInt(u64, d[16..24], .little);
        if (off_u64 > bytes.len or len_u64 > bytes.len - off_u64) return error.InvalidVoice;
        const off: usize = @intCast(off_u64);
        const len: usize = @intCast(len_u64);
        const slice = bytes[off .. off + len];
        if (std.mem.eql(u8, tag, "META")) meta_slice = slice;
        if (std.mem.eql(u8, tag, "STYL")) styl_slice = slice;
        if (std.mem.eql(u8, tag, "VITS")) vits_slice = slice;
        if (std.mem.eql(u8, tag, "LEXI")) lexi_slice = slice;
    }

    const meta = meta_slice orelse return error.InvalidVoice;
    var v = try parseVoiceJson(allocator, meta);
    errdefer v.deinit(allocator);

    if (styl_slice) |st| {
        if (st.len < 4) return error.InvalidVoice;
        const rows = std.mem.readInt(u16, st[0..2], .little);
        const dim = std.mem.readInt(u16, st[2..4], .little);
        if (rows == 0 or rows > 512 or dim != voice_mod.style_dim) return error.InvalidVoice;
        const count: usize = @as(usize, rows) * @as(usize, dim);
        if (st.len < 4 + count * 4) return error.InvalidVoice;
        const vec = try allocator.alloc(f32, count);
        for (0..count) |k| {
            const val: f32 = @bitCast(std.mem.readInt(u32, st[4 + k * 4 ..][0..4], .little));
            if (!std.math.isFinite(val)) {
                allocator.free(vec);
                return error.InvalidVoice;
            }
            vec[k] = val;
        }
        v.style_rows = rows;
        v.style_vector = vec;
    }

    if (vits_slice) |vs| {
        if (vs.len < 4) return error.InvalidVoice;
        const dim: usize = std.mem.readInt(u32, vs[0..4], .little);
        if (dim == 0 or dim > 4096 or vs.len < 4 + dim * 4) return error.InvalidVoice;
        const emb = try allocator.alloc(f32, dim);
        for (0..dim) |k| {
            const val: f32 = @bitCast(std.mem.readInt(u32, vs[4 + k * 4 ..][0..4], .little));
            if (!std.math.isFinite(val)) {
                allocator.free(emb);
                return error.InvalidVoice;
            }
            emb[k] = val;
        }
        v.vits_embed = emb;
    }

    if (lexi_slice) |lx| {
        v.lexicon_json = try allocator.dupe(u8, lx);
    }

    return v;
}

fn getStr(obj: std.json.ObjectMap, key: []const u8) ?[]const u8 {
    const v = obj.get(key) orelse return null;
    return if (v == .string) v.string else null;
}
fn getBool(obj: std.json.ObjectMap, key: []const u8) ?bool {
    const v = obj.get(key) orelse return null;
    return if (v == .bool) v.bool else null;
}
fn getInt(obj: std.json.ObjectMap, key: []const u8) ?i64 {
    const v = obj.get(key) orelse return null;
    return if (v == .integer) v.integer else null;
}
fn getFloat(obj: std.json.ObjectMap, key: []const u8) ?f32 {
    const v = obj.get(key) orelse return null;
    const raw: f32 = switch (v) {
        .float => |f| @floatCast(f),
        .integer => |n| @floatFromInt(n),
        else => return null,
    };
    return if (std.math.isFinite(raw)) raw else null;
}

fn appendJsonStr(buf: *std.ArrayList(u8), allocator: std.mem.Allocator, s: []const u8) !void {
    try buf.append(allocator, '"');
    for (s) |c| switch (c) {
        '"' => try buf.appendSlice(allocator, "\\\""),
        '\\' => try buf.appendSlice(allocator, "\\\\"),
        '\n' => try buf.appendSlice(allocator, "\\n"),
        '\r' => try buf.appendSlice(allocator, "\\r"),
        '\t' => try buf.appendSlice(allocator, "\\t"),
        0x08 => try buf.appendSlice(allocator, "\\b"),
        0x0c => try buf.appendSlice(allocator, "\\f"),
        0x00...0x07, 0x0b, 0x0e...0x1f => {
            var esc: [6]u8 = undefined;
            try buf.appendSlice(allocator, std.fmt.bufPrint(&esc, "\\u{x:0>4}", .{c}) catch unreachable);
        },
        else => try buf.append(allocator, c),
    };
    try buf.append(allocator, '"');
}

test "zvoice binary pack round-trip preserves EQ, saturation, styles, and detects SHA-256 tamper" {
    const a = std.testing.allocator;
    const blend = @import("blend.zig");
    var style = blend.deterministicBaseStyle("settlers.jupiter");
    const recipe =
        \\{"id":"settlers.jupiter","name":"Jupiter","prosody":{"pitch_semitones":-2.5},
        \\ "fx":{"eq":[{"type":"low_shelf","freq_hz":160,"gain_db":3.5,"q":0.7}],
        \\       "saturation":{"mode":"tube","drive":0.25},"compressor":{"enabled":true,"threshold_db":-18,"ratio":3.0}},
        \\ "styles":{"commanding":{"speaking_rate":0.88,"pitch_semitones":-3.0,"expressiveness":1.4}}}
    ;
    var v = try parseVoiceJson(a, recipe);
    defer v.deinit(a);
    v.style_rows = 1;
    v.style_vector = try a.dupe(f32, &style);
    const vits_emb = [_]f32{ 0.125, -0.5, 0.75, 0.25 };
    v.vits_embed = try a.dupe(f32, &vits_emb);

    const packed_bytes = try writeZvoice(a, &v);
    defer a.free(packed_bytes);

    var reloaded = try loadFromBytes(a, packed_bytes);
    defer reloaded.deinit(a);
    try std.testing.expectEqualStrings("settlers.jupiter", reloaded.id);
    try std.testing.expectEqual(@as(usize, 1), reloaded.style_rows);
    try std.testing.expectEqual(@as(usize, 1), reloaded.fx.eq_count);
    try std.testing.expectApproxEqAbs(@as(f32, 3.5), reloaded.fx.eq_bands[0].gain_db, 0.05);
    try std.testing.expectEqual(voice_mod.SaturationMode.tube, reloaded.fx.saturation_mode);
    try std.testing.expectEqual(@as(usize, 1), reloaded.styles.len);
    try std.testing.expectEqualStrings("commanding", reloaded.styles[0].name);
    try std.testing.expectApproxEqAbs(style[42], reloaded.style_vector[42], 1e-6);
    try std.testing.expectEqual(@as(usize, 4), reloaded.vits_embed.len);
    try std.testing.expectApproxEqAbs(@as(f32, -0.5), reloaded.vits_embed[1], 1e-6);

    // Control characters in description must round-trip as valid JSON, and out-of-range DSP fields clamp safely
    const tricky = "{\"id\":\"t\",\"name\":\"A\\tB\",\"description\":\"Line1\\r\\nLine2\",\"prosody\":{\"speaking_rate\":-5,\"formant_shift\":99},\"fx\":{\"compressor\":{\"ratio\":0}}}";
    var vt = try parseVoiceJson(a, tricky);
    defer vt.deinit(a);
    try std.testing.expect(vt.prosody.speaking_rate >= 0.4);
    try std.testing.expect(vt.fx.compressor_ratio >= 1.0);
    const rejson = try writeVoiceJson(a, &vt);
    defer a.free(rejson);
    var vt2 = try parseVoiceJson(a, rejson);
    defer vt2.deinit(a);
    try std.testing.expectEqualStrings("A\tB", vt2.name);

    // Flip 1 byte in payload -> must fail with CorruptVoicePack
    packed_bytes[packed_bytes.len - 1] ^= 0x01;
    try std.testing.expectError(error.CorruptVoicePack, parseZvoice(a, packed_bytes));
}
