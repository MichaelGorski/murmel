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

The large model through `murmel-bench audio large`, same recordings: 6 errors in 254 words, 0.9 to 1.1 s per recording. Its very first start takes about a minute.

## The three speech models

Nano is the default for dictation and live captions, Large for final transcripts, because they get fewer words wrong. TinyASR was the default in 2.3 only and stays in the settings; `murmel-bench` shows whether a later version of it catches up. `murmel-bench audio <tiny|nano|large>` with 80 recordings from FLEURS (the first 40 different sentences of the test sets de_de and en_us, real speakers), another spelling of a word or number counts as wrong:

| Model | German, words wrong | English, words wrong | Median time | On the disk |
|---|---:|---:|---:|---:|
| TinyASR (c2e03f2, packs fr-de and en-es-it-pt) | 79/943 (8.4 %) | 74/854 (8.7 %) | 0.13 s, 0.08 s | 80 MB |
| Cohere Nano | 33/943 (3.5 %) | 35/854 (4.1 %) | 0.19 s, 0.15 s | 0.8 GB |
| Cohere Large | 30/943 (3.2 %) | 25/854 (2.9 %) | 0.85 s, 0.72 s | 8.4 GB |

TinyASR runs on the processor, needs 250 MB of memory and loads in 0.2 s. The others run on the Neural Engine, and their very first start takes 20 s to a minute.

A TinyASR pack knows German or English, never both. A small model (tinylid) hears which one is spoken: in 432 clips of 2 to 20 s from the same recordings it was wrong 19 times, but never with more than 90 % of the likelihood. So Murmel cuts at pauses, listens to every piece and takes the most likely order of languages, in which a change is as rare as one in six. The same recordings joined to long ones, German loud and English soft:

| | Words wrong |
|---|---:|
| only German, 10 min | 77/943 (8.2 %) |
| only English, 7 min | 72/854 (8.4 %) |
| the language changes after every third sentence, 16 min | 139/1761 (7.9 %) |
| after every sentence, 16 min | 247/1797 (13.7 %) |

A German, an English and a German sentence in one dictation: 0 of 30 words wrong; Cohere Nano leaves out the English one (13 of 30). A single English word in a German sentence stays with the German pack ("Friday" became "Freedy"). An hour of speech takes about 40 s.

The test meeting below as a call: TinyASR 20/268, 4 of 4 speakers, 23 of 23 turns; in one room with one microphone 50/268. The transcript takes 3 s once the models have been loaded before.

## Models that you add

The same 80 recordings with two Whisper models in the ggml format (`murmel-bench audio <file.bin> <folder>`), on the GPU:

| Model | German, words wrong | English, words wrong | File |
|---|---:|---:|---:|
| Whisper large-v3-turbo, q5_0 | 40/943 (4.2 %) | 35/854 (4.1 %) | 574 MB |
| Whisper base | 187/943 (19.8 %) | 94/854 (11.0 %) | 148 MB |

The test meeting below as a call, with large-v3-turbo: 16/268, 4 of 4 speakers, 23 of 23 turns, 18 s with loading.

Other chat models for the cleanup (`murmel-bench text Tests/Fixtures/cleanup-cases.json <file.gguf>`). They get general instructions with three examples instead of the words that Text Edit was trained on:

| Model | Passed | Median time |
|---|---:|---:|
| **Text Edit 2B** (built in) | 15/16 | 0.19 s |
| Qwen3.5 9B, Q4_K_M | 14/16 | 0.92 s |
| Llama 3.2 3B Instruct, Q4_K_M | 12/16 | 0.40 s |

For the transforms further down, Llama 3.2 3B passes 13/20 and the built-in Qwen3.5 9B 20/20: for writing, take a larger model.

What a model adds or leaves out is still checked: if an answer has too many words that nobody said, the text stays as it was spoken.

## Meetings

These are the numbers with Cohere Large.

`murmel-bench meeting large <folder>` with the German test meeting (Tests/Fixtures/meeting: four macOS voices, 23 turns, 133 s, two tracks), through the same steps as in the app:

| Seating | Speakers found | Turns | Words wrong or with the wrong person |
|---|---:|---:|---:|
| Call: one person here, three remote | 4 of 4 | 23 of 23 | 17/268 |
| Three in this room, one remote | 4 of 4 | 23 of 23 | 17/268 |
| All four in one room, one microphone | 4 of 4 | 20 of 23 | 43/268 |

Most of the 17 are other spellings of numbers ("12.000" for "zwölftausend") and one name ("Peter" for "Petra"). Speaker separation was also tried with VBx: 22 turns and 25/268, so Nemotron 3 stayed. Voice prints of the same voice reach 0.95 or more, of different voices 0.63 or less; from 0.72 on Murmel offers a name as a guess.

A meeting of one hour (the test meeting 27 times) in the signed app: transcript 3 min 13 s, summary 65 s, peak memory footprint 1.8 GB, sound file 11 MB instead of 115 MB, still exactly three voices on that track.

These are synthetic voices without background noise. Real calls will be harder.

## Summary model

`murmel-bench summary <model> Tests/Fixtures/meeting Tests/Fixtures/meeting-en`: a German and a longer English conversation with known facts (names, decisions, tasks, open questions, numbers, and proposals that were withdrawn).

| Model | German | English | Time | File |
|---|---:|---:|---:|---:|
| **Qwen3.5 9B, Q4_K_M** | 17/17 | 21/23 | 23 s, 37 s | 5.7 GB |
| Qwen3.5 4B, Q4_K_M | 17/17 | 21/23 | 21 s, 31 s | 3.0 GB |
| Gemma 4 26B A4B, QAT Q4_0 | 12/17 | 13/23 | 11 s, 9 s | 14.4 GB |

Gemma writes well but leaves out whole subjects; asked expressly for completeness it reaches 14/17 and 16/23. The 9B model finds as many of the known facts as the 4B model, but it reports the decision against dark mode, which the 4B model misses, and more detail (38 points instead of 30 in the English meeting). No model invented a number in these runs.

## Transforms and questions

`murmel-bench rewrite <model> Tests/Fixtures/transform-cases.json`: 20 texts (Polish, Prompt, Shorten, List, Translate, spoken commands, own rules), each checked for what must stay, what must not appear, and length. With the first version of the requests:

| Model | Passed | Median time | Loading |
|---|---:|---:|---:|
| **Qwen3.5 9B, Q4_K_M** | 18/20 | 1.1 s | 2.8 s |
| Qwen3.5 4B, Q4_K_M | 18/20 | 0.7 s | 1.3 s |

The numbers hide a difference that reading the answers shows: the 4B model turned "ob du das Angebot schon hast" into "wolltest du das Angebot schon haben". The 9B model is on the disk for the summaries anyway, so Murmel uses it. After naming the language and the form of address in the request, it passes 20/20, median 1.3 s.

`murmel-bench ask <model> Tests/Fixtures`: 12 questions to the two test meetings, two dictations and a note, some in the other language than the source, two without an answer in the library. 12/12, 2 to 6 s each. The time in a question ("gestern", "last week", "im November") is read by plain code, because the model took the wrong days in 3 of 12 cases.

## The whole app

Murmel 2.0 (release build, M3 Max, 26 December 2026): ready 0.8 s after the start once macOS knows the models, 308 MB memory footprint at rest, 0.3 to 0.9 % of one core at rest. A dictated sentence of 6 s is text after 0.4 s.

A library with 10,000 dictations, measured in the slower debug build by the test `tenThousandDictationsStayFast`: grouping by day 0.02 s, search 0.03 s, first layout of Home 0.33 s.

Spoken signs were checked with synthetic voices through the recogniser and the rules. After a pause of 0.3 s, the recogniser puts a sign in front of "press enter" on its own; without a pause it often does not, and then Murmel writes the words instead of sending the message.
