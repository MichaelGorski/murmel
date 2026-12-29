# What Murmel is built on

Murmel itself is under the [GNU General Public License, version 3](LICENSE). The parts below have their own licences; those of the libraries in the app are compatible with it.

## In the app

| Part | For | Licence |
|---|---|---|
| [llama.cpp](https://github.com/ggml-org/llama.cpp) | text models | MIT, Copyright (c) 2023-2026 The ggml authors |
| [whisper.cpp](https://github.com/ggml-org/whisper.cpp) | Whisper models that you add | MIT, Copyright (c) 2023-2026 The ggml authors |
| [TinyASR](https://github.com/dkaraush/tinyasr) | speech, built into `Vendor/TinyASR.xcframework` | Apache 2.0, text beside the library |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | Cohere Transcribe and the separation of voices | Apache 2.0 |
| [fastcluster](https://github.com/fastcluster/fastcluster), [VBx](https://github.com/BUTSpeechFIT/VBx) (parts of FluidAudio) | grouping of voices | BSD 2-Clause, Apache 2.0 |

`scripts/build-app.sh` puts the texts of these licences into the app.

## Models

They are not in this repository and not in the app. `scripts/fetch-models.sh` downloads them from their makers.

| Model | For | Licence, as stated there |
|---|---|---|
| [Cohere Transcribe 2.0 Nano](https://huggingface.co/FluidInference/cohere-transcribe-2.0-nano-coreml) and [2.0](https://huggingface.co/FluidInference/cohere-transcribe-2.0-coreml) | speech | Apache 2.0 |
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) | speech | Apache 2.0 |
| [OpenWhispr Text Edit 2B](https://huggingface.co/OpenWhispr/openwhispr-text-edit-2b-GGUF) | cleanup | AGPL 3.0 |
| [Qwen3.5 9B](https://huggingface.co/unsloth/Qwen3.5-9B-GGUF) | writing | Apache 2.0 |
| [Nemotron 3 Diarization](https://huggingface.co/FluidInference/nemotron-3-diarization-coreml) | who speaks when | OpenMDW 1.1 |
| [CAM++](https://huggingface.co/FluidInference/campplus-coreml) | known voices | the one of [FunASR](https://github.com/modelscope/FunASR) |

Thank you to everyone who made them, not least to OpenWhispr for the cleanup model.

## MIT License of llama.cpp and whisper.cpp

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
