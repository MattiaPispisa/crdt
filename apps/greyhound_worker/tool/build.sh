#!/usr/bin/env bash
# Usage: build.sh <entrypoint> <output>
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <entrypoint> <output>" >&2
  exit 64
fi

root="$(cd "$(dirname "$0")/../../.." && pwd)"
if [[ -n "${DART:-}" ]]; then
  dart="$DART"
elif [[ -x "$root/.fvm/flutter_sdk/bin/dart" ]]; then
  dart="$root/.fvm/flutter_sdk/bin/dart"
else
  dart=dart
fi

mkdir -p "$(dirname "$2")"
"$dart" compile js -O2 --csp --no-source-maps -o "$2" "$1"
