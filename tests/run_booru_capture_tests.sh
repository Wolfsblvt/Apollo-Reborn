#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
xcrun clang -fobjc-arc -fblocks -framework Foundation -I src \
  src/ApolloBooruCapture.m tests/booru_capture_tests.m -o "$scratch/booru_capture_tests"
python3 tests/booru_capture_receiver.py "$scratch/booru_capture_tests"
