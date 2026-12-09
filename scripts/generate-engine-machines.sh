#!/bin/bash
# Generates the engine's state machines from their models with the current compiler.
#
#   scripts/generate-engine-machines.sh           rewrite Sources/SwiftTLA/Generated
#   scripts/generate-engine-machines.sh --check   fail if a committed machine differs from
#                                                 what the current compiler generates
#
# Each model in Sources/SwiftTLAEngineModels is expanded to plain Swift by swifttla-generate
# and committed into the runtime, which cannot use the macro plugin itself.
set -euo pipefail

mode="${1:-write}"
[[ "$mode" == write || "$mode" == --check ]] || { sed -n '2,8p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

swift build --product swifttla-generate >&2
tool="$(swift build --product swifttla-generate --show-bin-path)/swifttla-generate"
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

status=0
for model in Sources/SwiftTLAEngineModels/*.swift; do
    name="$(basename "$model")"
    "$tool" "$model" "$scratch/expanded.swift"
    # The runtime is the SwiftTLA module, so the generated file imports neither it nor the macros.
    grep -v -E '^import SwiftTLA(Macros)?$' "$scratch/expanded.swift" > "$scratch/$name"
    target="Sources/SwiftTLA/Generated/$name"
    if [[ "$mode" == --check ]]; then
        if ! diff -q "$scratch/$name" "$target" >/dev/null 2>&1; then
            echo "generate-engine-machines: $target is not what the current compiler generates from $model" >&2
            diff -u "$target" "$scratch/$name" | head -40 >&2 || true
            status=1
        fi
    else
        mkdir -p Sources/SwiftTLA/Generated
        cp "$scratch/$name" "$target"
        echo "generate-engine-machines: wrote $target"
    fi
done
[[ "$status" -eq 0 && "$mode" == --check ]] && echo "generate-engine-machines: committed machines match the current compiler"
exit "$status"
