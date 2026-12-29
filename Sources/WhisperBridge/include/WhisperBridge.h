// The few calls of whisper.cpp that Murmel needs, without its headers: they bring another version of ggml than
// llama.cpp does, and Swift cannot see both.
#pragma once
#include <stdbool.h>
#include <stdint.h>

/// NULL if the file is not a Whisper model that can be used.
void *_Nullable murmel_whisper_open(const char *_Nonnull path);
void murmel_whisper_close(void *_Nonnull model);
/// Recognises 16 kHz mono sound, in the language that is spoken. Every segment is one word or a part of one.
bool murmel_whisper_run(void *_Nonnull model, const float *_Nonnull samples, int count);
int murmel_whisper_segments(void *_Nonnull model);
const char *_Nullable murmel_whisper_text(void *_Nonnull model, int segment);
/// Hundredths of a second.
int64_t murmel_whisper_start(void *_Nonnull model, int segment);
int64_t murmel_whisper_end(void *_Nonnull model, int segment);
