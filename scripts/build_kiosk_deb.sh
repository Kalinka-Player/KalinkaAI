#!/usr/bin/env bash
# Build the kalinka-kiosk Debian package: the app built for flutter-pi (direct
# DRM/KMS rendering, no X or Wayland), for the now-playing display on the
# server's own screen. Cross-builds on an x64 Linux host.
#
#   scripts/build_kiosk_deb.sh             # build the bundle, then the .deb
#   scripts/build_kiosk_deb.sh --no-build  # package an existing bundle
#
#   --profile   a build to measure on a Pi (see CONTRIBUTING.md). It replaces
#               the installed kiosk until a release is installed over it
#   --cpu=CPU   tune the engine: pi3-64, pi4-64 or pi5-64. The default runs on
#               the Pi 3, 4 and 5
#
# Output: build/deb/kalinka-kiosk_<version>_arm64.deb. With --profile or --cpu,
# the version ends in the time of the build.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)
[ -n "$VERSION" ] || { echo "could not read version from pubspec.yaml" >&2; exit 1; }

BUILD=1
MODE=release
CPU=generic
for arg in "$@"; do
  case "$arg" in
    --no-build) BUILD=0 ;;
    --profile) MODE=profile ;;
    --cpu=*) CPU=${arg#--cpu=} ;;
    *) echo "unknown option $arg" >&2; exit 1 ;;
  esac
done

if ! GIT_DESCRIBE=$(git describe --tags --dirty 2>/dev/null); then
  DIRTY=""
  git diff --quiet HEAD 2>/dev/null || DIRTY="-dirty"
  GIT_DESCRIBE="v${VERSION}-g$(git rev-parse --short HEAD)${DIRTY}"
fi

BUNDLE=build/flutter-pi/$CPU-$MODE
if [ "$BUILD" = 1 ]; then
  echo "Building flutter-pi bundle, version: $GIT_DESCRIBE"
  OPTIONS=(--cpu="$CPU")
  [ "$MODE" = release ] || OPTIONS+=("--$MODE")
  scripts/build_flutterpi_bundle.sh "${OPTIONS[@]}" \
    --dart-define=KALINKA_FLUTTER_PI=true \
    --dart-define=GIT_DESCRIBE="$GIT_DESCRIBE"
fi
[ -x "$BUNDLE/flutter-pi" ] || { echo "$BUNDLE missing — run without --no-build first" >&2; exit 1; }

# Say in the package's version what is not the build releases ship, and when it
# was built: apt skips a package whose version is already installed.
SUFFIX=
[ "$CPU" = generic ] || SUFFIX+="+${CPU%-64}"
[ "$MODE" = release ] || SUFFIX+="+$MODE"
[ -z "$SUFFIX" ] || VERSION+="$SUFFIX.$(date -u +%Y%m%d%H%M%S)"
PKG="kalinka-kiosk_${VERSION}_arm64"
STAGE="build/deb/${PKG}"
LIB="$STAGE/usr/lib/kalinka-kiosk"
rm -rf "$STAGE"
mkdir -p "$STAGE/DEBIAN" "$LIB/bundle" "$STAGE/usr/lib/systemd/system"

tar -C "$BUNDLE" --exclude=./.last_build_id -cf - . |
  tar -C "$LIB/bundle" -xf -
install -m 0755 packaging/kiosk/kalinka-kiosk-{ctl,cec} "$LIB/"
install -Dm 0644 -t "$STAGE/usr/lib/udev/rules.d" packaging/kiosk/*.rules
install -m 0644 packaging/kiosk/systemd/*.service packaging/kiosk/systemd/*.path \
  "$STAGE/usr/lib/systemd/system/"

sed "s/@VERSION@/${VERSION}/" packaging/kiosk/debian/control > "$STAGE/DEBIAN/control"
for script in postinst prerm postrm; do
  install -m 0755 "packaging/kiosk/debian/$script" "$STAGE/DEBIAN/"
done

OUT="build/deb/${PKG}.deb"
dpkg-deb --root-owner-group --build "$STAGE" "$OUT"

echo "Built $OUT"
dpkg-deb --info "$OUT"
