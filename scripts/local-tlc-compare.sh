#!/bin/bash
# Compares upstream example cases with TLC on this machine: explores the generated native
# machine, runs the pinned TLC on the generated TLA+, and requires the two graphs to be equal.
# This is the same comparison the manual "Independent Validation Pipeline" workflow makes.
#
# usage: scripts/local-tlc-compare.sh <case-id> [<case-id> ...]
#
# Case IDs are in Verification/FiniteGraph/cases.json. Evidence goes to
# .build/local-tlc-compare/<case-id>/. The exit status is non-zero if any case is not exact.
set -euo pipefail

[[ $# -ge 1 ]] || { sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 64; }
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
command -v jq >/dev/null || { echo "local-tlc-compare: jq is required" >&2; exit 2; }

# The validation wrapper builds the corpus CLI under its memory guard and prints its path.
validator="$(scripts/local-validation.sh port-build 4 release | tail -n 1)"
[[ -x "$validator" ]] || { echo "local-tlc-compare: the corpus CLI was not built" >&2; exit 2; }

export FINITE_GRAPH_TOOL_ROOT="$root/.build/finite-graph-tools"
scripts/setup-finite-graph-tools.sh --tool-root "$FINITE_GRAPH_TOOL_ROOT" --skip-inputs

evidence="$root/.build/local-tlc-compare"
failed=()
for case_id in "$@"; do
    maximum_states="$(jq -er --arg id "$case_id" '
        [.cases[] | select(.id == $id) | .exploration.maximumStateLimit]
        | if length == 0 then 10000000 elif length == 1 then [10000000, .[0]] | max
          else error("duplicate case ID") end' Verification/FiniteGraph/cases.json)"
    # The corpus CLI refuses an output folder that exists, so each case starts from an empty one.
    work="$evidence/$case_id"
    rm -rf "$work"
    mkdir -p "$work"
    result=failed
    if "$validator" oracle run --case "$case_id" --output "$work/oracle" --maximum-states "$maximum_states" \
        && "$validator" native run --case "$case_id" --output "$work/native" --maximum-states "$maximum_states" \
        && "$validator" compare run --case "$case_id" --native "$work/native" --oracle "$work/oracle" \
            --output "$work/comparison"; then
        result="$(jq -r '.result' "$work/comparison/$case_id/comparison.json")"
    fi
    echo "local-tlc-compare: $case_id: $result"
    [[ "$result" == exact ]] || failed+=("$case_id")
done

if [[ ${#failed[@]} -gt 0 ]]; then
    echo "local-tlc-compare: not exact: ${failed[*]}" >&2
    exit 1
fi
echo "local-tlc-compare: all $# cases are exact"
