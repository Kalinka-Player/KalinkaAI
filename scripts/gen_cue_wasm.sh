#!/usr/bin/env bash
# Regenerate the seekable FLAC and WAV decoder used by the browser worker.
# Needs Emscripten (tested with 7.0.5) on PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
headers=$(mktemp -d)
trap 'rm -rf "$headers"' EXIT
rev=dfbebc36e7a17a0f9511798c1bd77d96f0e74413
for file in dr_flac.h dr_wav.h; do
    curl -fsSL "https://raw.githubusercontent.com/mackron/dr_libs/$rev/$file" -o "$headers/$file"
done
(cd "$headers" && sha256sum -c <<'HASHES'
bd569c910a7c465e481fd50af84e2871e81e2154e30ac510d98f953cc0d5a546  dr_flac.h
b5e762adf507b1d7ed02bc479475b5520a80522f32fa8e25701c4279e50f5969  dr_wav.h
HASHES
)
emcc scripts/cue_decoder.c -I"$headers" -O3 -DNDEBUG --no-entry -sENVIRONMENT=worker \
    -sMODULARIZE -sEXPORT_NAME=createCueDecoder -sASYNCIFY -sEXPORTED_RUNTIME_METHODS=HEAPF32,ccall \
    -sFILESYSTEM=0 -sALLOW_MEMORY_GROWTH -sMAXIMUM_MEMORY=67108864 -o web/cue/decoder.js
chmod 644 web/cue/decoder.{js,wasm}
