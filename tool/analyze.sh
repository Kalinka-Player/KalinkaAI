#!/usr/bin/env bash
# Analyze the app as CI's Analyze job does, on the Flutter versions that
# .github/workflows/tests.yml sets.
#
#   bash tool/analyze.sh          # on FLUTTER_VERSION
#   bash tool/analyze.sh --kiosk  # on KIOSK_FLUTTER_VERSION: plain flutter analyze
#
# 3.50 deprecates package:flutter/material.dart and cupertino.dart for the
# material_ui and cupertino_ui packages, and finds rendering.dart imports
# redundant that 3.47.9 still needs. Those infos pass; every other issue
# fails. Drop the allowlist when the kiosk leaves 3.47.9.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "${GITHUB_ACTIONS:+::error::}$*" >&2; exit 1; }

case "$*" in
  "") kiosk= version_var=FLUTTER_VERSION ;;
  --kiosk) kiosk=1 version_var=KIOSK_FLUTTER_VERSION ;;
  *) echo "usage: bash tool/analyze.sh [--kiosk]" >&2; exit 2 ;;
esac

# On another Flutter version, a mode passes or fails falsely.
want=$(sed -nE "s/^ *$version_var: *[\"']?([^\"' ]+).*/\1/p" .github/workflows/tests.yml)
[ -n "$want" ] || fail "could not read $version_var from .github/workflows/tests.yml"
have=$(flutter --version --machine | sed -nE 's/^ *"frameworkVersion": *"([^"]+)".*/\1/p')
[ "$have" = "$want" ] ||
  fail "tool/analyze.sh${1:+ $1} runs on Flutter $want ($version_var), not ${have:-unknown}"

if [ -n "$kiosk" ]; then
  flutter analyze || fail "flutter analyze failed"
  exit 0
fi

log=$(mktemp)
trap 'rm -f "$log"' EXIT
# The "N issues found" total goes to stderr.
flutter analyze --no-fatal-infos 2>&1 | tee "$log" || fail "flutter analyze failed"

# An output format this script can't read must fail, not let every info through.
# Flutter separates the fields with - on Windows.
listed=$(grep -cE '^ *(error|warning|info) (•|-) ' "$log" || true)
if grep -q '^No issues found!' "$log"; then
  total=0
else
  total=$(sed -nE 's/^([0-9]+) issues? found\..*/\1/p' "$log")
fi
[ "$listed" = "$total" ] ||
  fail "could not read flutter analyze's output: $listed issue lines, total ${total:-missing}"

if grep -E '^ *info (•|-) ' "$log" | grep -vE \
    -e "'package:flutter/(material|cupertino)\.dart' is deprecated" \
    -e "The import of 'package:flutter/rendering\.dart' is unnecessary"; then
  fail "flutter analyze reported the infos above"
fi
