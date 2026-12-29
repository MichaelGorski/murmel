#!/bin/bash
# Builds Vendor/TinyASR.xcframework from the source at a fixed commit. Only needed for another version: the result is in
# the repository, so that building Murmel needs no Rust.
set -euo pipefail
cd "$(dirname "$0")/.."
commit=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
git init -q "$work/source"
git -C "$work/source" remote add origin https://github.com/dkaraush/tinyasr.git
# Without the 1.3 GB of models in the same repository.
git -C "$work/source" sparse-checkout set --no-cone /Cargo.toml /LICENSE /src/ /include/
git -C "$work/source" fetch -q --depth 1 --filter=blob:none origin "$commit"
git -C "$work/source" checkout -q FETCH_HEAD
# Without the folders of this Mac in the library.
export RUSTFLAGS="--remap-path-prefix=$HOME=/home --remap-path-prefix=$work=/work"
MACOSX_DEPLOYMENT_TARGET=27.0 cargo build --release --features c-api --target aarch64-apple-darwin --manifest-path "$work/source/Cargo.toml"
library="$work/source/target/aarch64-apple-darwin/release/libtinyasr.a"
strip -S -x "$library"
mkdir "$work/headers"
cp "$work/source/include/tinyasr.h" "$work/source/include/tinylid.h" "$work/headers/"
printf 'module TinyASR {\n    header "tinyasr.h"\n    header "tinylid.h"\n    export *\n}\n' > "$work/headers/module.modulemap"
rm -rf Vendor/TinyASR.xcframework
xcodebuild -create-xcframework -library "$library" -headers "$work/headers" -output Vendor/TinyASR.xcframework
cp "$work/source/LICENSE" Vendor/TinyASR.xcframework/
