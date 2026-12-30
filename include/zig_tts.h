/*
 * zig-tts C99 ABI.
 *
 * Every exported symbol carries a _v1 version suffix. Option structs begin with `size` so new
 * fields can be appended without breaking binary compatibility. Anything allocated here is freed
 * through its matching destroy/free export.
 */
#ifndef ZIG_TTS_H
#define ZIG_TTS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum ztts_status_t {
  ZTTS_OK = 0,
  ZTTS_INVALID_ARGUMENT = 1,
  ZTTS_IO_ERROR = 2,
  ZTTS_INVALID_MODEL = 3,
  ZTTS_INVALID_VOICE = 4,
  ZTTS_INVALID_AUDIO = 5,
  ZTTS_TEXT_TOO_LARGE = 6,
  ZTTS_OUT_OF_MEMORY = 7,
  ZTTS_UNSUPPORTED = 8,
  ZTTS_SYNTHESIS_FAILED = 9
} ztts_status_t;

typedef enum ztts_engine_kind_t {
  ZTTS_ENGINE_AUTO = 0,
  ZTTS_ENGINE_KOKORO = 1,
  ZTTS_ENGINE_VITS = 2,
  ZTTS_ENGINE_FORMANT = 3
} ztts_engine_kind_t;

typedef enum ztts_audio_format_t {
  ZTTS_FORMAT_WAV_S16 = 0,
  ZTTS_FORMAT_WAV_F32 = 1,
  ZTTS_FORMAT_FLAC = 2,
  ZTTS_FORMAT_WAV_ADPCM = 3,
  ZTTS_FORMAT_PCM_S16 = 4,
  ZTTS_FORMAT_PCM_F32 = 5,
  ZTTS_FORMAT_AIFF = 6
} ztts_audio_format_t;

typedef struct ztts_engine ztts_engine_t;
typedef struct ztts_voice ztts_voice_t;
typedef struct ztts_audio ztts_audio_t;

typedef struct ztts_engine_options_v1 {
  uint32_t size;
  uint32_t threads;
  uint8_t allow_fallback;
  uint8_t _pad[3];
} ztts_engine_options_v1;

typedef struct ztts_blend_entry_v1 {
  const char *voice_id;
  float weight;
  float prosody_weight; /* < 0 reuses weight */
} ztts_blend_entry_v1;

typedef struct ztts_voice_traits_v1 {
  uint32_t size;
  float age;
  float depth;
  float warmth;
  float rasp;
  float breathiness;
  float expressiveness;
  float speaking_rate;
  float pitch_semitones;
  float formant_shift;
} ztts_voice_traits_v1;

typedef struct ztts_synth_options_v1 {
  uint32_t size;
  uint32_t engine; /* ztts_engine_kind_t */
  const char *locale;
  const char *style;
  float speed;
  float pitch_semitones;
  uint32_t sample_rate;
  uint32_t _pad0;
  uint64_t seed;
  uint8_t apply_fx;
  uint8_t strict_markup;
  uint8_t _pad1[6];
} ztts_synth_options_v1;

typedef struct ztts_audio_stats_v1 {
  uint32_t size;
  float rms_db;
  float peak_db;
  float silence_ratio;
  double duration_sec;
  size_t clipped_samples;
} ztts_audio_stats_v1;

uint32_t ztts_version_v1(void);
const char *ztts_last_error_v1(void);
size_t ztts_preset_count_v1(void);
const char *ztts_preset_id_v1(size_t index);
const char *ztts_resolve_alias_v1(const char *voice_id);
ztts_status_t ztts_strip_markup_v1(const char *text, size_t text_len, uint8_t **out_clean, size_t *out_len);
ztts_status_t ztts_analyze_pcm_v1(const float *pcm, size_t sample_count, uint32_t sample_rate, ztts_audio_stats_v1 *out_stats);
ztts_status_t ztts_analyze_audio_bytes_v1(const uint8_t *audio_bytes, size_t audio_len, ztts_audio_stats_v1 *out_stats);

ztts_status_t ztts_engine_create_v1(const ztts_engine_options_v1 *opts, ztts_engine_t **out);
bool ztts_engine_has_kokoro_v1(const ztts_engine_t *engine);
bool ztts_engine_has_vits_v1(const ztts_engine_t *engine);
ztts_status_t ztts_engine_load_kokoro_bytes_v1(ztts_engine_t *engine, const uint8_t *bytes, size_t len);
ztts_status_t ztts_engine_load_vits_bytes_v1(ztts_engine_t *engine, const uint8_t *bytes, size_t len);
ztts_status_t ztts_engine_add_lexicon_v1(ztts_engine_t *engine, const char *locale, const char *word, const char *ipa);
ztts_status_t ztts_engine_load_lexicon_json_v1(ztts_engine_t *engine, const char *json_bytes, size_t json_len, const char *default_locale);
void ztts_engine_destroy_v1(ztts_engine_t *engine);

ztts_status_t ztts_voice_load_preset_v1(ztts_engine_t *engine, const char *preset_id, ztts_voice_t **out);
ztts_status_t ztts_voice_load_bytes_v1(ztts_engine_t *engine, const uint8_t *bytes, size_t len, ztts_voice_t **out);
ztts_status_t ztts_voice_blend_v1(
    ztts_engine_t *engine,
    const char *name,
    const ztts_blend_entry_v1 *entries,
    size_t entry_count,
    const ztts_voice_traits_v1 *traits,
    ztts_voice_t **out);
ztts_status_t ztts_voice_clone_pcm_v1(
    ztts_engine_t *engine,
    const char *name,
    const float *pcm,
    size_t sample_count,
    uint32_t sample_rate,
    uint32_t refine_steps,
    ztts_voice_t **out);
ztts_status_t ztts_voice_clone_bytes_v1(
    ztts_engine_t *engine,
    const char *name,
    const uint8_t *audio_bytes,
    size_t audio_len,
    uint32_t refine_steps,
    ztts_voice_t **out);
ztts_status_t ztts_phonemize_v1(
    ztts_engine_t *engine,
    const char *text,
    size_t text_len,
    const char *locale,
    uint8_t **out_ipa,
    size_t *out_len);
ztts_status_t ztts_render_dialogue_v1(
    ztts_engine_t *engine,
    const char *script_json,
    size_t json_len,
    uint8_t **out_wav,
    size_t *out_wav_len,
    uint8_t **out_vtt,
    size_t *out_vtt_len);
ztts_status_t ztts_render_dialogue_srt_v1(
    ztts_engine_t *engine,
    const char *script_json,
    size_t json_len,
    uint8_t **out_wav,
    size_t *out_wav_len,
    uint8_t **out_srt,
    size_t *out_srt_len);
ztts_status_t ztts_voice_to_json_v1(const ztts_voice_t *voice, uint8_t **out_json, size_t *out_len);
ztts_status_t ztts_voice_pack_v1(const ztts_voice_t *voice, uint8_t **out_bytes, size_t *out_len);
float ztts_voice_similarity_v1(const ztts_voice_t *voice_a, const ztts_voice_t *voice_b);
size_t ztts_voice_style_count_v1(const ztts_voice_t *voice);
ztts_status_t ztts_voice_style_name_v1(const ztts_voice_t *voice, size_t index, uint8_t **out_name, size_t *out_len);
ztts_status_t ztts_voice_id_v1(const ztts_voice_t *voice, uint8_t **out_id, size_t *out_len);
ztts_status_t ztts_voice_name_v1(const ztts_voice_t *voice, uint8_t **out_name, size_t *out_len);
const char *ztts_voice_locale_v1(const ztts_voice_t *voice);
void ztts_voice_destroy_v1(ztts_voice_t *voice);

ztts_status_t ztts_synthesize_v1(
    ztts_engine_t *engine,
    const ztts_voice_t *voice,
    const char *text,
    size_t text_len,
    const ztts_synth_options_v1 *opts,
    ztts_audio_t **out);

typedef bool (*ztts_stream_callback_v1)(
    const float *samples,
    size_t sample_count,
    uint32_t sample_rate,
    size_t clause_index,
    size_t total_clauses,
    void *user_data);

ztts_status_t ztts_synthesize_stream_v1(
    ztts_engine_t *engine,
    const ztts_voice_t *voice,
    const char *text,
    size_t text_len,
    const ztts_synth_options_v1 *opts,
    ztts_stream_callback_v1 callback,
    void *user_data);

const float *ztts_audio_samples_v1(const ztts_audio_t *audio, size_t *out_len);
uint32_t ztts_audio_sample_rate_v1(const ztts_audio_t *audio);
const char *ztts_audio_ipa_v1(const ztts_audio_t *audio);
float ztts_audio_lufs_v1(const ztts_audio_t *audio);
float ztts_audio_true_peak_db_v1(const ztts_audio_t *audio);
double ztts_audio_rtf_v1(const ztts_audio_t *audio);
ztts_engine_kind_t ztts_audio_engine_v1(const ztts_audio_t *audio);
ztts_status_t ztts_audio_encode_v1(
    const ztts_audio_t *audio,
    ztts_audio_format_t format,
    uint8_t **out_bytes,
    size_t *out_len);
void ztts_bytes_free_v1(uint8_t *bytes, size_t len);
void ztts_audio_destroy_v1(ztts_audio_t *audio);

#ifdef __cplusplus
}
#endif

#endif /* ZIG_TTS_H */
