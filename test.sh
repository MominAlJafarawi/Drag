#!/bin/zsh
# Builds and runs every self-test, printing each result.
set -e
cd "$(dirname "$0")"
./build.sh --no-install >/dev/null
"${TMPDIR:-/tmp}/drag-build/Drag.app/Contents/MacOS/Drag" --selftest "${TMPDIR:-/tmp}/drag-selftest"
