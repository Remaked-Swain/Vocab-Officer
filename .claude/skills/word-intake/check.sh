#!/bin/bash
# Checks an intake result file with the app's own code before it is applied.
# usage: check.sh <request.json> <result.json>
set -euo pipefail

SKILL_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SKILL_DIR/../../.." && pwd)"
SOURCES=()
while IFS= read -r file; do
  SOURCES+=("$file")
done < <(find "$ROOT_DIR/Vocab" -name '*.swift' ! -name 'VocabApp.swift' | sort)

# The build takes a while, so it is reused until a source changes.
CACHE_DIR="${TMPDIR:-/tmp}/vocab-word-intake"
KEY="$(cat "${SOURCES[@]}" "$SKILL_DIR/check.swift" | shasum -a 256 | cut -c1-16)"
BINARY="$CACHE_DIR/check-$KEY"
if [[ ! -x "$BINARY" ]]; then
  mkdir -p "$CACHE_DIR"
  rm -f "$CACHE_DIR"/check-*
  if ! xcrun swiftc -swift-version 5 -parse-as-library -j8 -suppress-warnings -module-name IntakeCheck \
    -target "$(uname -m)-apple-macos26.0" "${SOURCES[@]}" "$SKILL_DIR/check.swift" \
    -o "$BINARY.partial" 2> "$CACHE_DIR/build.log"; then
    echo "FAILED        the checker did not build; see $CACHE_DIR/build.log" >&2
    exit 2
  fi
  mv "$BINARY.partial" "$BINARY"
fi
exec "$BINARY" "$@"
