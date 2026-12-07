#!/bin/bash
# Тесты ядра (App/Core) без Xcode: обычный swiftc на Linux или macOS.
# SWIFTC можно задать снаружи; на macOS берётся системный.
set -euo pipefail
cd "$(dirname "$0")/.."
SWIFTC="${SWIFTC:-swiftc}"
OUT="${TMPDIR:-/tmp}/echoreader-core-tests"
"$SWIFTC" -O App/Core/*.swift Tests/main.swift -o "$OUT"
"$OUT"
