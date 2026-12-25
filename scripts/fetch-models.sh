#!/bin/bash
# Downloads the models Murmel reads from disk. The app itself has no network access. Safe to run again: finished files are skipped.
set -euo pipefail
export HF_HUB_DISABLE_TELEMETRY=1
models="$HOME/Library/Application Support/Murmel/Models"
get() { uvx --from huggingface_hub hf download "$@"; }
# The repositories also hold older exports of the same networks, which the app does not load.
old=(--exclude '*.mlpackage/*' --exclude '*cohere_encoder.mlmodelc/*' --exclude '*cohere_encoder_v2.mlmodelc/*'
    --exclude '*external_v3*' --exclude '*external_v4*')
get FluidInference/cohere-transcribe-2.0-nano-coreml --include 'q8/*' "${old[@]}" --local-dir "$models/cohere-nano"
get OpenWhispr/openwhispr-text-edit-2b-GGUF openwhispr-text-edit-2b-v1-Q4_K_M.gguf --local-dir "$models/text"
get unsloth/Qwen3.5-9B-GGUF Qwen3.5-9B-Q4_K_M.gguf --local-dir "$models/text"
get FluidInference/nemotron-3-diarization-coreml --include learnable_sil_emb.bin 'monolithic/v2/Nemotron3Diarizer_offline.mlmodelc/*' \
    --local-dir "$models/nemotron3-diarization"
get FluidInference/campplus-coreml --include 'CamPlus*_v2.mlmodelc/*' --local-dir "$models/campplus"
get FluidInference/cohere-transcribe-2.0-coreml --include 'f16/*' "${old[@]}" --local-dir "$models/cohere-large"
