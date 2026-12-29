#!/bin/bash
# Proves on the signed app that macOS blocks its connections while the models still run.
# Optional: a sound file to dictate, or `--meeting <sound file>` with the other side of a call. Without one, a spoken test sentence.
# `--model <file>` before that adds a model of your own, tries it and removes it again.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${APP:-dist/Murmel.app}"
if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'security.network'; then
    echo "FAIL the app may use the network"; exit 1
fi
check=(--check)
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
if [ "${1:-}" = --meeting ]; then check=(--check-meeting); shift; fi
if [ "${1:-}" = --model ]; then
    # Without a click in a window, the app may read only this folder.
    folder="$HOME/Library/Application Support/Murmel"
    mkdir -p "$folder"
    shelf="$(mktemp -d "$folder/check.XXXXXX")"; trap 'rm -rf "$work" "$shelf"' EXIT
    cp -c "$2" "$shelf/" 2> /dev/null || cp "$2" "$shelf/"
    check=(--check-model "$shelf/$(basename "$2")"); shift 2
fi
if [ $# -gt 0 ]; then sound="$1"; else
    sound="$work/speech.aiff"; say -v Anna -o "$sound" "Können wir das Treffen auf Dienstag legen? Nein, warte, auf Donnerstag um 15 Uhr."
fi
afconvert -f WAVE -d LEI16@16000 -c 1 "$sound" "$work/speech.wav"
tail -c +45 "$work/speech.wav" | "$app/Contents/MacOS/Murmel" "${check[@]}"
