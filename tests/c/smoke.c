/* Strict C99 ABI smoke test for libzig-tts. */
#include <string.h>

#include "zig_tts.h"

int main(void) {
  if (ztts_version_v1() == 0) return 1;

  ztts_engine_t *eng = NULL;
  ztts_engine_options_v1 eopts;
  memset(&eopts, 0, sizeof eopts);
  eopts.size = sizeof eopts;
  eopts.threads = 2;
  eopts.allow_fallback = 1;
  if (ztts_engine_create_v1(&eopts, &eng) != ZTTS_OK || !eng) return 2;

  ztts_voice_t *jupiter = NULL;
  if (ztts_voice_load_preset_v1(eng, "settlers.jupiter", &jupiter) != ZTTS_OK || !jupiter) return 3;

  const char *line = "Fill the treasury with honest gold!";
  ztts_audio_t *audio = NULL;
  if (ztts_synthesize_v1(eng, jupiter, line, strlen(line), NULL, &audio) != ZTTS_OK || !audio) return 4;

  size_t n_samples = 0;
  const float *samples = ztts_audio_samples_v1(audio, &n_samples);
  if (!samples || n_samples < 4000) return 5;
  if (ztts_audio_sample_rate_v1(audio) != 24000) return 6;

  uint8_t *wav = NULL;
  size_t wav_len = 0;
  if (ztts_audio_encode_v1(audio, ZTTS_FORMAT_WAV_S16, &wav, &wav_len) != ZTTS_OK || wav_len < 44) return 7;
  if (memcmp(wav, "RIFF", 4) != 0) return 8;
  ztts_audio_stats_v1 wav_stats;
  memset(&wav_stats, 0, sizeof wav_stats);
  wav_stats.size = sizeof wav_stats;
  if (ztts_analyze_audio_bytes_v1(wav, wav_len, &wav_stats) != ZTTS_OK || wav_stats.duration_sec <= 0.2) return 29;
  ztts_bytes_free_v1(wav, wav_len);
  if (ztts_engine_has_kokoro_v1(eng) || ztts_engine_has_vits_v1(eng)) return 30;
  const uint8_t bogus[4] = { 'B', 'A', 'D', '!' };
  if (ztts_engine_load_kokoro_bytes_v1(eng, bogus, sizeof bogus) != ZTTS_INVALID_MODEL) return 37;
  if (ztts_engine_load_vits_bytes_v1(eng, bogus, sizeof bogus) != ZTTS_INVALID_MODEL) return 38;
  if (ztts_engine_add_lexicon_v1(eng, "en", "Zigtropolis", "z\xc9\xaa\xc9\xa1\xcb\x88t\xc9\xb9\xc9\x91p\xc9\x99l\xc9\xaas") != ZTTS_OK) return 34;
  uint8_t *lex_ipa = NULL;
  size_t lex_ipa_len = 0;
  if (ztts_phonemize_v1(eng, "Zigtropolis", 11, "en", &lex_ipa, &lex_ipa_len) != ZTTS_OK || !lex_ipa) return 35;
  if (lex_ipa_len < 5 || memcmp(lex_ipa, "z\xc9\xaa\xc9\xa1", 5) != 0) return 36;
  ztts_bytes_free_v1(lex_ipa, lex_ipa_len);

  uint8_t *ipa = NULL;
  size_t ipa_len = 0;
  if (ztts_phonemize_v1(eng, line, strlen(line), "en", &ipa, &ipa_len) != ZTTS_OK || !ipa || ipa_len < 4) return 9;
  ztts_bytes_free_v1(ipa, ipa_len);

  const char *dlg_json = "{\"sample_rate\":24000,\"stereo\":true,\"turns\":["
                         "{\"voice\":\"alloy\",\"speaker\":\"Alloy\",\"text\":\"Ready.\",\"pan\":-0.4},"
                         "{\"voice\":\"onyx\",\"speaker\":\"Onyx\",\"text\":\"Steady.\",\"pan\":0.4}]}";
  uint8_t *dlg_wav = NULL;
  size_t dlg_wav_len = 0;
  uint8_t *dlg_vtt = NULL;
  size_t dlg_vtt_len = 0;
  if (ztts_render_dialogue_v1(eng, dlg_json, strlen(dlg_json), &dlg_wav, &dlg_wav_len, &dlg_vtt, &dlg_vtt_len) != ZTTS_OK) return 10;
  if (!dlg_wav || dlg_wav_len < 44 || memcmp(dlg_wav, "RIFF", 4) != 0) return 11;
  if (!dlg_vtt || dlg_vtt_len < 16 || memcmp(dlg_vtt, "WEBVTT", 6) != 0) return 12;
  ztts_bytes_free_v1(dlg_wav, dlg_wav_len);
  ztts_bytes_free_v1(dlg_vtt, dlg_vtt_len);

  uint8_t *dlg_srt_wav = NULL;
  size_t dlg_srt_wav_len = 0;
  uint8_t *dlg_srt = NULL;
  size_t dlg_srt_len = 0;
  if (ztts_render_dialogue_srt_v1(eng, dlg_json, strlen(dlg_json), &dlg_srt_wav, &dlg_srt_wav_len, &dlg_srt, &dlg_srt_len) != ZTTS_OK) return 13;
  if (!dlg_srt || dlg_srt_len < 16 || memcmp(dlg_srt, "1\n00:00:", 8) != 0) return 14;
  ztts_bytes_free_v1(dlg_srt_wav, dlg_srt_wav_len);
  ztts_bytes_free_v1(dlg_srt, dlg_srt_len);

  if (ztts_audio_true_peak_db_v1(audio) > -0.5f) return 15;
  if (ztts_audio_rtf_v1(audio) < 0.0) return 16;
  if (ztts_audio_engine_v1(audio) != ZTTS_ENGINE_FORMANT) return 18;
  if (ztts_voice_similarity_v1(jupiter, jupiter) < 0.99f) return 19;
  if (ztts_voice_style_count_v1(jupiter) == 0) return 27;
  uint8_t *st_name = NULL;
  size_t st_len = 0;
  if (ztts_voice_style_name_v1(jupiter, 0, &st_name, &st_len) != ZTTS_OK || !st_name || st_len == 0) return 28;
  ztts_bytes_free_v1(st_name, st_len);

  uint8_t *vid = NULL;
  size_t vid_len = 0;
  if (ztts_voice_id_v1(jupiter, &vid, &vid_len) != ZTTS_OK || vid_len != 16 || memcmp(vid, "settlers.jupiter", 16) != 0) return 31;
  ztts_bytes_free_v1(vid, vid_len);

  uint8_t *vname = NULL;
  size_t vname_len = 0;
  if (ztts_voice_name_v1(jupiter, &vname, &vname_len) != ZTTS_OK || vname_len == 0) return 32;
  ztts_bytes_free_v1(vname, vname_len);
  if (strcmp(ztts_voice_locale_v1(jupiter), "en") != 0) return 33;

  uint8_t *aiff = NULL;
  size_t aiff_len = 0;
  if (ztts_audio_encode_v1(audio, ZTTS_FORMAT_AIFF, &aiff, &aiff_len) != ZTTS_OK || !aiff || aiff_len < 44) return 20;
  if (memcmp(aiff, "FORM", 4) != 0) return 21;
  ztts_bytes_free_v1(aiff, aiff_len);

  uint8_t *vjson = NULL;
  size_t vjson_len = 0;
  if (ztts_voice_to_json_v1(jupiter, &vjson, &vjson_len) != ZTTS_OK || !vjson || vjson_len < 32) return 17;
  ztts_bytes_free_v1(vjson, vjson_len);

  if (strcmp(ztts_resolve_alias_v1("verse"), "royal_herald") != 0) return 22;

  const char *ssml = "<speak>Hail [Q'nqüra](/kənˈkjʊəɹə/)!</speak>";
  uint8_t *clean = NULL;
  size_t clean_len = 0;
  if (ztts_strip_markup_v1(ssml, strlen(ssml), &clean, &clean_len) != ZTTS_OK || !clean) return 23;
  if (clean_len != 14 || memcmp(clean, "Hail Q'nq\xc3\xbcr" "a!", 14) != 0) return 24;
  ztts_bytes_free_v1(clean, clean_len);

  ztts_audio_stats_v1 stats;
  memset(&stats, 0, sizeof stats);
  stats.size = sizeof stats;
  if (ztts_analyze_pcm_v1(samples, n_samples, 24000, &stats) != ZTTS_OK) return 25;
  if (stats.duration_sec <= 0.2 || stats.peak_db <= -60.0f) return 26;

  ztts_audio_destroy_v1(audio);
  ztts_voice_destroy_v1(jupiter);
  ztts_engine_destroy_v1(eng);
  return 0;
}
