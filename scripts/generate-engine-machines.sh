#!/bin/bash
# Generates the engine's state machines from their models with the current compiler.
#
#   scripts/generate-engine-machines.sh           rewrite Sources/SwiftTLA/Engine until the machines
#                                                 are a fixed point (see below)
#   scripts/generate-engine-machines.sh --check   fail unless the committed machines are a fixed point
#
# Each model in Sources/EngineModels is expanded to plain Swift by swifttla-generate
# and committed into the runtime, which cannot use the macro plugin itself. The shared types and
# libraries the models link (EngineGraphs.swift) sit beside them and take the same route: the runtime
# cannot declare them itself, because the macros they use come from a module that depends on it.
#
# The compiler runs some of these machines itself (DependencyOrder, ShortestTraceSearch,
# PostOrderClosure, VisibleSymbols and StronglyConnectedComponents, in Lowerer,
# FormalModule, Specializer, SpecCompilation (the export) and the macro's helper reader), so
# swifttla-generate is built from the committed machines and then regenerates them. The committed
# machines are right for this tree only when they are a fixed point: a
# swifttla-generate built with the committed machines generates exactly the committed machines.
# --check proves that, and that a second generation gives the same bytes. A hand-edited machine is
# not a fixed point: its text comes from its model and the emitter, and an edit can change only what
# the compiler decides (an order, a flag), not the text the emitter writes for that model.
# What --check cannot see is a wrong model whose machine reproduces itself. The model's invariants
# (its model tests and the TLC tests) and the plain-Swift witness tests, which run the committed
# machine, catch that; CI runs both.
#
# Write mode regenerates, rebuilds swifttla-generate with the new machines and regenerates again,
# until nothing changes (at most three rounds). A change to the emitter therefore needs no special
# order: round one runs the old machines, which still compile, and writes the new text; round two
# runs the new text and must write it again. If round two writes something else, the emitter change
# changed what an algorithm computes, and the script fails.
# Recovery when a regenerated machine does not compile or breaks the compiler: put the last good
# machines back (git checkout -- Sources/SwiftTLA/Engine), fix the emitter, and run this script
# again. The committed machines are always a valid starting point as long as the runtime API they call
# still exists, so change that API in two steps: add the new API, regenerate, then remove the old one.
#
# Build swifttla-generate in release for the fixed-point check.
set -euo pipefail

mode="${1:-write}"
[[ "$mode" == write || "$mode" == --check ]] || { sed -n '2,6p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

# Builds swifttla-generate from the tree as it is, then writes every machine into directory $1.
generate() {
    swift build -c debug --product swifttla-generate >&2
    local tool
    tool="$(swift build -c debug --product swifttla-generate --show-bin-path)/swifttla-generate"
    mkdir -p "$1"
    for model in Sources/EngineModels/*.swift; do
        local name
        name="$(basename "$model")"
        "$tool" "$model" "$scratch/expanded.swift"
        # The runtime is the SwiftTLA module, so the generated file imports neither it nor the macros.
        grep -v -E '^import SwiftTLA(Macros|Declarations)?$' "$scratch/expanded.swift" > "$1/$name"
    done
    # The shared types and libraries the built-in model plugin links: every one the models declare.
    "$tool" --linked Sources/EngineModels "$1/EngineSharedDeclarations.swift"
}

# Lists the machines in $1 that differ from the committed ones, and committed machines without a model.
differences() {
    local found=0
    for generated in "$1"/*.swift; do
        local target
        target="Sources/SwiftTLA/Engine/$(basename "$generated")"
        if ! diff -q "$generated" "$target" >/dev/null 2>&1; then
            echo "$target"
            found=1
        fi
    done
    for target in Sources/SwiftTLA/Engine/*.swift; do
        [[ -e "$1/$(basename "$target")" ]] || { echo "$target"; found=1; }
    done
    return "$found"
}

if [[ "$mode" == --check ]]; then
    generate "$scratch/first"
    if stale="$(differences "$scratch/first")"; then
        generate "$scratch/second"
        if ! diff -r -q "$scratch/first" "$scratch/second" >/dev/null; then
            echo "generate-engine-machines: two generations from the same tree differ" >&2
            diff -r -u "$scratch/first" "$scratch/second" | head -40 >&2 || true
            exit 1
        fi
        echo "generate-engine-machines: the committed machines are a fixed point of the compiler built with them"
        exit 0
    fi
    for target in $stale; do
        echo "generate-engine-machines: $target is not what a compiler built with the committed machines generates" >&2
        if [[ -e "$scratch/first/$(basename "$target")" ]]; then
            diff -u "$target" "$scratch/first/$(basename "$target")" | head -40 >&2 || true
        else
            echo "generate-engine-machines: it has no model in Sources/EngineModels" >&2
        fi
    done
    exit 1
fi

for round in 1 2 3; do
    rm -rf "$scratch/round"
    generate "$scratch/round"
    if differences "$scratch/round" >/dev/null; then
        echo "generate-engine-machines: fixed point after round $round"
        exit 0
    fi
    rm -f Sources/SwiftTLA/Engine/*.swift
    cp "$scratch/round"/*.swift Sources/SwiftTLA/Engine/
    echo "generate-engine-machines: round $round rewrote Sources/SwiftTLA/Engine"
done
echo "generate-engine-machines: the machines did not reach a fixed point in three rounds;" \
    "the compiler built with them generates different machines" >&2
exit 1
