#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CASES_FILE="${TEMPORAL_SYMMETRY_CASES:-$PROJECT_ROOT/Verification/TemporalSymmetryConformance/cases.json}"
TOOL_ROOT="${FINITE_GRAPH_TOOL_ROOT:-$PROJECT_ROOT/.build/finite-graph-tools}"

usage() {
    echo "Usage: $0 --output <directory> [--validator <executable>]" >&2
    exit 2
}

OUTPUT=""
VALIDATOR=""
while [ "$#" -gt 0 ]; do
    case "$1" in
        --output) [ -z "$OUTPUT" ] || usage; OUTPUT="${2:-}"; shift 2 ;;
        --validator) [ -z "$VALIDATOR" ] || usage; VALIDATOR="${2:-}"; [ -x "$VALIDATOR" ] || usage; shift 2 ;;
        *) usage ;;
    esac
done
[ -n "$OUTPUT" ] || usage

if [ -e "$OUTPUT" ]; then
    echo "temporal-symmetry: output already exists: $OUTPUT" >&2
    exit 2
fi

export TEMPORAL_SYMMETRY_CASES="$CASES_FILE"
export FINITE_GRAPH_TOOL_ROOT="$TOOL_ROOT"

"$SCRIPT_DIR/setup-finite-graph-tools.sh" --tool-root "$TOOL_ROOT" >/dev/null
unset FINITE_GRAPH_GITHUB_TOKEN

(
    if [ -n "$VALIDATOR" ]; then
        exec "$VALIDATOR" temporal-symmetry run --output "$OUTPUT"
    fi
    cd "$PROJECT_ROOT"
    swift run --disable-automatic-resolution --configuration release -Xswiftc -warnings-as-errors -j "${SWIFT_BUILD_JOBS:-1}" tlc-validate temporal-symmetry run --output "$OUTPUT"
)
