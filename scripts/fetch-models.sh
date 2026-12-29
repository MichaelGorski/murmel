#!/bin/bash
# Downloads the models that Murmel reads from the disk. The app itself has no network access.
#   dictation   2.1 GB   speak and get clean text
#   meetings    8.1 GB   also meetings, summaries, transforms and questions
#   all        16.5 GB   also the most accurate transcripts of meetings (the default)
# Safe to run again: what is there is skipped.
set -euo pipefail
export HF_HUB_DISABLE_TELEMETRY=1
models="$HOME/Library/Application Support/Murmel/Models"
choice="${1:-all}"
case "$choice" in dictation | meetings | all) ;; *) sed -n '2,6s/^# \{0,1\}//p' "$0"; exit 2 ;; esac
if command -v hf > /dev/null; then hf=(hf)
elif command -v uvx > /dev/null; then hf=(uvx --from huggingface_hub hf)
else echo "This needs uv, which runs the download tool of Hugging Face: brew install uv"; exit 1; fi
get() { "${hf[@]}" download "$@"; }
# The repositories also hold older exports of the same networks, which the app does not load.
old=(--exclude '*.mlpackage/*' --exclude '*cohere_encoder.mlmodelc/*' --exclude '*cohere_encoder_v2.mlmodelc/*'
    --exclude '*external_v3*' --exclude '*external_v4*')

# Speech to text for dictation (Cohere Nano), the small one to choose in the settings (TinyASR), and the cleanup.
get FluidInference/cohere-transcribe-2.0-nano-coreml --include 'q8/*' "${old[@]}" --local-dir "$models/cohere-nano"
get TelegramMessenger/TinyASR --revision 0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239 models/fr-de.tzf.gz models/en-es-it-pt.tzf.gz \
    models/tinylid.bin.gz models/silero_vad.onnx.gz --local-dir "$models/tinyasr"
gunzip -kf "$models"/tinyasr/models/*.gz
get OpenWhispr/openwhispr-text-edit-2b-GGUF openwhispr-text-edit-2b-v1-Q4_K_M.gguf --local-dir "$models/text"
if [ "$choice" = dictation ]; then exit; fi

# Who speaks when, known voices, and everything that is written.
get FluidInference/nemotron-3-diarization-coreml --include learnable_sil_emb.bin --include 'monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/*' \
    --local-dir "$models/nemotron3-diarization"
get FluidInference/campplus-coreml --include 'CamPlus*_v2.mlmodelc/*' --local-dir "$models/campplus"
get unsloth/Qwen3.5-9B-GGUF Qwen3.5-9B-Q4_K_M.gguf --local-dir "$models/text"
if [ "$choice" = meetings ]; then exit; fi

# The final transcript of a meeting. Without it, TinyASR or a model of your own writes that.
get FluidInference/cohere-transcribe-2.0-coreml --include 'f16/*' "${old[@]}" --local-dir "$models/cohere-large"
