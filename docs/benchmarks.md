# Benchmarks

## Which speech model

Word error rate in percent, lower is better. Source: [Open ASR Leaderboard](https://huggingface.co/spaces/hf-audio/open_asr_leaderboard), version of 23 December 2026, read on 25 December 2026. It is run independently of the model makers.

| Model | Runs on this Mac | German | English | AMI meetings |
|---|---|---:|---:|---:|
| Azure Speech 09-2026 (best in German) | no, cloud | 1.78 | | |
| **Cohere Transcribe 2.0** | yes | **2.03** | **4.97** | **6.52** |
| ElevenLabs Scribe v2 | no, cloud | 2.28 | | |
| OpenAI gpt-transcribe | no, cloud | 2.84 | | |
| **Cohere Transcribe 2.0 Nano** | yes | 3.42 | 5.77 | 7.70 |
| Parakeet Ultra | yes | 3.78 | 6.56 | 8.42 |
| Ribbon 1 (OpenWhispr's default) | yes | 3.82 | 5.92 | 7.64 |
| Qwen3-ASR 1.7B | yes | 3.88 | 6.15 | 8.31 |
| Whisper large-v3 | yes | 4.00 | | |

Empty cells were not looked up. Cohere Transcribe 2.0 is the best open model in German and third overall.

## Cleanup model

14 own German, English and mixed cases (fillers, self-corrections, questions and commands that must not be answered):

| Model | Passed | Median time |
|---|---:|---:|
| OpenWhispr Text Edit 2B | 13/14 | 0.19 s |
| Qwen3.5 4B with examples | 12/14 | 0.36 s |

Qwen translated one mixed sentence into German and refused one harmless dictation.

Inside Murmel (`murmel-bench text Tests/Fixtures/cleanup-cases.json`), with the exact request the model was trained on and two more cases for the own dictionary, Text Edit 2B passes 15/16, median 0.25 s, slowest 0.6 s. Loading takes 0.3 to 1 s, the very first start 9 s. Peak memory footprint 440 MB, plus the 1.3 GB model file, which macOS can drop and read again.

## Murmel's speech engine on this Mac (M3 Max)

Nano through `murmel-bench audio nano`, 12 read recordings from FLEURS (6 German, 6 English, 4 to 18 s): 8 errors in 254 words, 0.11 to 0.20 s per recording, 220 MB peak memory. Loading takes 0.2 s; only the very first start took 16 s, while macOS prepared the model.
