#include "WhisperBridge.h"
#include <stdio.h>
#include <whisper/whisper.h>

static void quiet(enum ggml_log_level level, const char *text, void *data) {}

/// whisper.cpp crashes on a kind of number that it does not know, and takes a file that ends too early for a model without content.
static bool is_sound(const char *path) {
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    // The magic number and eleven sizes, the last of which is the kind of number.
    int32_t header[12];
    bool sound = fread(header, sizeof header, 1, file) == 1 && header[0] == 0x67676d6c;
    if (sound) {
        int32_t kind = header[11] % 1000;
        sound = (kind >= 0 && kind <= 4) || (kind >= 7 && kind <= 14);
    }
    // The smallest model has 31 MB, and what comes before the content less than one.
    sound = sound && fseek(file, 0, SEEK_END) == 0 && ftell(file) > 10000000;
    fclose(file);
    return sound;
}

void *murmel_whisper_open(const char *path) {
    if (!is_sound(path)) return NULL;
    whisper_log_set(quiet, NULL);
    struct whisper_context_params parameters = whisper_context_default_params();
    parameters.use_gpu = true;
    parameters.flash_attn = true;
    return whisper_init_from_file_with_params(path, parameters);
}

void murmel_whisper_close(void *model) { whisper_free(model); }

bool murmel_whisper_run(void *model, const float *samples, int count) {
    struct whisper_full_params parameters = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    parameters.print_progress = false;
    parameters.print_realtime = false;
    parameters.print_timestamps = false;
    parameters.print_special = false;
    parameters.language = whisper_is_multilingual(model) ? "auto" : "en";
    parameters.no_context = true;
    parameters.suppress_nst = true;
    // One segment per word is how whisper.cpp gives the time of a word.
    parameters.token_timestamps = true;
    parameters.max_len = 1;
    parameters.split_on_word = true;
    return whisper_full(model, parameters, samples, count) == 0;
}

int murmel_whisper_segments(void *model) { return whisper_full_n_segments(model); }
const char *murmel_whisper_text(void *model, int segment) { return whisper_full_get_segment_text(model, segment); }
int64_t murmel_whisper_start(void *model, int segment) { return whisper_full_get_segment_t0(model, segment); }
int64_t murmel_whisper_end(void *model, int segment) { return whisper_full_get_segment_t1(model, segment); }
