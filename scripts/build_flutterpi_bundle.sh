#!/usr/bin/env bash
# Build the app for flutter-pi on 64-bit Raspberry Pis, on an x64 Linux host,
# with the flutter command alone: Flutter builds the assets and the kernel,
# and the gen_snapshot matching flutter-pi's engine compiles that to arm64.
#
#   scripts/build_flutterpi_bundle.sh [--profile] [--cpu=CPU] [--dart-define=KEY=VALUE]...
#
#   --profile   for measuring on a Pi: keeps the VM service, for DevTools
#   --cpu=CPU   the engine's tuning: generic (default, any 64-bit Pi),
#               pi3-64, pi4-64 or pi5-64
#
# Output: build/flutter-pi/<cpu>-<release|profile>, given on the last line.
#
# Downloads are checked against scripts/flutterpi.sha256. A new Flutter version
# has a new engine: the script then prints the lines to add there.
set -euo pipefail
cd "$(dirname "$0")/.."

FLUTTERPI_VERSION=1.1.1
SUMS=scripts/flutterpi.sha256

MODE=release
CPU=generic
ARGS=()
for arg in "$@"; do
  case "$arg" in
    --profile) MODE=profile ;;
    --cpu=*) CPU=${arg#--cpu=} ;;
    # assemble takes these encoded.
    --dart-define=*) ARGS+=("--dart-define=$(printf %s "${arg#--dart-define=}" | base64 -w0)") ;;
    *) echo "unknown option $arg" >&2; exit 1 ;;
  esac
done
case "$CPU" in
  generic) ENGINE_CPU=aarch64-generic ;;
  pi3-64 | pi4-64 | pi5-64) ENGINE_CPU=$CPU ;;
  *) echo "unknown --cpu=$CPU" >&2; exit 1 ;;
esac
[ "$(uname -sm)" = "Linux x86_64" ] || { echo "needs an x64 Linux host" >&2; exit 1; }

# First, as a new Flutter prints its own setup before the output of whatever
# command comes first, which would spoil the JSON below.
flutter pub get
FLUTTER_JSON=$(flutter --version --machine)
REVISION=$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["engineRevision"])' "$FLUTTER_JSON")

CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/kalinka-flutterpi
mkdir -p "$CACHE"
MISSING=0

# Download $2 to the cache as $1, unless it is there; check it either way.
fetch() {
  local name=$1 url=$2 file=$CACHE/$1 want got
  mkdir -p "$(dirname "$file")"
  if [ ! -f "$file" ]; then
    echo "Downloading $name"
    if ! curl -fL --no-progress-meter --retry 3 --retry-all-errors -o "$file.part" "$url"; then
      echo "could not download $url" >&2
      echo "On a 404, flutter-ci may have no engine for this Flutter version yet." >&2
      exit 1
    fi
    mv "$file.part" "$file"
  fi
  want=$(awk -v name="$name" '$2 == name { print $1 }' "$SUMS")
  got=$(sha256sum "$file" | cut -d' ' -f1)
  if [ -z "$want" ]; then
    echo "$got  $name" >&2
    MISSING=1
  elif [ "$want" != "$got" ]; then
    rm "$file"
    echo "$name: checksum is $got, not $want" >&2
    exit 1
  fi
}

ENGINE=$REVISION/engine-$ENGINE_CPU-$MODE.tar.xz
SNAPSHOT=$REVISION/gen-snapshot-Linux-X64-aarch64-generic-$MODE.tar.xz
FLUTTERPI=flutter-pi-$FLUTTERPI_VERSION/flutterpi-aarch64-linux-gnu-release.tar.xz
for name in "$ENGINE" "$SNAPSHOT"; do
  fetch "$name" "https://github.com/ardera/flutter-ci/releases/download/engine%2F$name"
done
fetch "$FLUTTERPI" "https://github.com/ardera/flutter-pi/releases/download/release%2F$FLUTTERPI_VERSION/${FLUTTERPI#*/}"
if [ "$MISSING" = 1 ]; then
  echo "Not in $SUMS: check the lines above against the releases, then add them." >&2
  exit 1
fi

OUT=build/flutter-pi/$CPU-$MODE
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
rm -rf "$OUT"
mkdir -p "$OUT"

# This target names Android as its platform, whose assets and shaders are
# those of Linux.
flutter assemble --output="$OUT" \
  -dTargetPlatform=linux-arm64 -dBuildMode="$MODE" -dTargetFile=lib/main.dart \
  -dTreeShakeIcons=true "${ARGS[@]}" copy_flutter_bundle
KERNEL=.dart_tool/flutter_build/$(cat "$OUT/.last_build_id")/app.dill

# flutter-pi looks for libraries in the bundle by path, so a package's own
# would need its manifest rewritten. None has any yet.
if [ -n "$(find "$OUT/native_assets" -type f 2>/dev/null)" ]; then
  echo "a package builds native libraries, which this script does not install:" >&2
  find "$OUT/native_assets" -type f >&2
  exit 1
fi

for name in "$ENGINE" "$SNAPSHOT" "$FLUTTERPI"; do tar -C "$WORK" -xf "$CACHE/$name"; done
"$WORK/gen_snapshot" --deterministic --snapshot_kind=app-aot-elf \
  --elf="$OUT/app.so" --strip "$KERNEL"
chmod 0755 "$OUT/app.so"
install -m 0755 "$WORK/libflutter_engine.so" "$OUT/"
FLUTTER_ROOT=$(python3 -c 'import json, sys; print(json.loads(sys.argv[1])["flutterRoot"])' "$FLUTTER_JSON")
install -m 0644 "$FLUTTER_ROOT/bin/cache/artifacts/engine/linux-x64/icudtl.dat" "$OUT/"
# Tells the launcher how to start this engine.
if [ "$MODE" = profile ]; then touch "$OUT/profile"; fi
# Last: build_kiosk_deb.sh takes a bundle that has it for a finished one.
install -m 0755 "$WORK/flutter-pi" "$OUT/"

echo "$OUT"
