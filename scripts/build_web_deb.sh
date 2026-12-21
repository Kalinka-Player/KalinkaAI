#!/usr/bin/env bash
# Build the architecture-independent kalinka-web Debian package: the Flutter
# web bundle, dropped where kalinka-server serves it (/usr/share/kalinka-web).
# Install alongside the server, then open http://<host>:<server-port>.
#
#   scripts/build_web_deb.sh             # build build/web, then the .deb
#   scripts/build_web_deb.sh --no-build  # package an existing build/web
#
# Output: build/deb/kalinka-web_<version>_all.deb
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)
[ -n "$VERSION" ] || { echo "could not read version from pubspec.yaml" >&2; exit 1; }

if [ "${1:-}" != "--no-build" ]; then
  # git-describe for the in-app version footer (same stamping as build_release.sh).
  if ! GIT_DESCRIBE=$(git describe --tags --dirty 2>/dev/null); then
    DIRTY=""
    git diff --quiet HEAD 2>/dev/null || DIRTY="-dirty"
    GIT_DESCRIBE="v${VERSION}-g$(git rev-parse --short HEAD)${DIRTY}"
  fi
  echo "Building web bundle, version: $GIT_DESCRIBE"
  # --wasm compiles the Dart app to WebAssembly (skwasm renderer) with a JS
  # + CanvasKit fallback bundled alongside it; the loader picks whichever the
  # browser supports, unless "Use WebAssembly" is off (see web/flutter_bootstrap.js).
  flutter build web --release --wasm --dart-define=GIT_DESCRIBE="$GIT_DESCRIBE"
fi
[ -d build/web ] || { echo "build/web missing — run without --no-build first" >&2; exit 1; }
# The supervisor also serves the setup hotspot's activation page from this package.
for f in index.html version.json flutter_bootstrap.js main.dart.js canvaskit/canvaskit.{js,wasm} \
         assets/FontManifest.json activate.html activate.css \
         audio/{files.js,files.wasm,FFmpeg-LICENSE.txt,Musepack-LICENSE.txt,README.txt} \
         cue/{worker.js,decoder.js,decoder.wasm} dsd/{dsd_worker.js,kalinka_dsd.js,kalinka_dsd.wasm}; do
  [ -f "build/web/$f" ] || { echo "build/web/$f missing — rebuild build/web" >&2; exit 1; }
done

PKG="kalinka-web_${VERSION}_all"
STAGE="build/deb/${PKG}"
rm -rf "$STAGE"
WEB="$STAGE/usr/share/kalinka-web"
mkdir -p "$STAGE/DEBIAN" "$WEB"

cp -r build/web/. "$WEB/"
# These files are only fetched by someone requesting decoder sources.
scripts/gen_file_wasm.sh --sources "$WEB/audio/source"
(
  cd "$WEB"
  grep -Fxq 'const bundle = new URL("./", document.baseURI);' flutter_bootstrap.js || {
    echo "Missing Kalinka bootstrap — rebuild build/web" >&2
    exit 1
  }
  digest=$(
    find flutter_bootstrap.js version.json main.dart.* canvaskit assets -type f -print0 |
      LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum
  )
  bundle="flutter-${digest:0:16}"
  mkdir "$bundle"
  mv main.dart.* "$bundle/"
  sed -i "s|^const bundle = .*|const bundle = new URL(\"$bundle/\", document.baseURI);|" flutter_bootstrap.js

  # Keep the original paths for cached pages and the supervisor's activation page.
  # package_info_plus looks for version.json relative to assetBase first.
  ln -s ../canvaskit ../assets ../version.json "$bundle/"
  if [ -f "$bundle/main.dart.wasm" ]; then
    ln -s "$bundle/main.dart.wasm" main.dart.wasm
  fi
  # If an old page asks for the app itself, revalidate the page first.
  echo 'if (performance.getEntriesByType("navigation")[0]?.type !== "reload") location.reload();' > main.dart.js
  # The old Wasm loader awaits import() and then calls compileStreaming.
  # Keep the import pending until navigation discards the old document.
  {
    cat main.dart.js
    echo 'await new Promise(() => {});'
  } > main.dart.mjs
)
sed "s/@VERSION@/${VERSION}/" packaging/web/debian/control > "$STAGE/DEBIAN/control"

OUT="build/deb/${PKG}.deb"
# --root-owner-group so bundle files are owned by root:root without fakeroot.
dpkg-deb --root-owner-group --build "$STAGE" "$OUT"

echo "Built $OUT"
dpkg-deb --info "$OUT"
