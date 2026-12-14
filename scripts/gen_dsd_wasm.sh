#!/usr/bin/env bash
# Rebuild web/dsd/kalinka_dsd.{js,wasm}, the browser renderer's DSD
# converter, from a KalinkaPlayer checkout (default ../KalinkaPlayer).
#
# The module is the renderer's own DSD reader, converter and quantiser, built
# by packages/kalinka-renderer/scripts/build_wasm.sh there; never edit the
# copies here. web/dsd/dsd_worker.js is this repo's own.
#
# Needs Emscripten on PATH: source <emsdk>/emsdk_env.sh first.
set -euo pipefail
cd "$(dirname "$0")/.."
player=$(cd "${1:-../KalinkaPlayer}" && pwd)
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
"$player/packages/kalinka-renderer/scripts/build_wasm.sh" "$out"
install -m 644 "$out/kalinka_dsd.js" "$out/kalinka_dsd.wasm" web/dsd/
echo "web/dsd built from KalinkaPlayer $(git -C "$player" describe --always --dirty)"
