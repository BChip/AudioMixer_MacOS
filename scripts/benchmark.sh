#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/AudioMixer-bench.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
swiftc -Osize -whole-module-optimization -target "$(uname -m)-apple-macosx15.0" \
    Sources/AudioMixer/{HAL,AppTap,AudioModel,ProcessIdentity}.swift scripts/benchmark/main.swift -o "$work/bench"
"$work/bench"
