#!/bin/bash
# Mutation tests for scripts/check-against-original.sh: each plants a mistake in a prepared case and must not match.
#
# usage: scripts/test-against-original.sh   (needs what check-against-original.sh needs)
set -uo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
failures=0

# must_fail <case> <expected line in the output> <shell run in the case's prepared folder>
must_fail() {
    local output
    output="$(AGAINST_ORIGINAL_MUTATION="$3" "$root/scripts/check-against-original.sh" "$1" 2>&1)"
    if [[ $? -ne 0 ]] && grep -qF "$2" <<<"$output"; then
        echo "caught: $1: $2"
    else
        echo "MISSED: $1 should fail with \"$2\""; sed 's/^/    /' <<<"$output"; failures=$((failures + 1))
    fi
}

# A port with its fairness deleted, where the case compares through a map. The restated Spec is updated with it, so
# only TLC's fairness check stands between this port and a match.
must_fail spanning "Temporal property OriginalFairness was violated" \
    'sed -i "s| /\\\\ WF_vars(Next2)||" Port.tla OriginalRefinesPort.tla'
# The same port with its Spec changed but the wrapper's restatement left alone.
must_fail spanning "the export's Spec is no longer the one OriginalRefinesPort.tla restates" \
    'sed -i "s| /\\\\ WF_vars(Next2)||" Port.tla'
# A port checked at a smaller size than the original's published configuration.
must_fail coffee-can-100 "the two runs checked different constants" \
    'sed -i "s/MaxBeanCount = 100/MaxBeanCount = 10/" PortRefinesOriginal.cfg'
# A port checked with another member of a set as a constant (the original's Counter is p1).
must_fail prisoners-0 "the two runs checked different constants" \
    'sed -i "s/Counter = p1/Counter = p2/" PortRefinesOriginal.cfg'
# The port's run without the original's replacement of Seq by bounded sequences.
must_fail majority "the original's configuration sets Seq, which the runs don't compare" \
    'sed -i "/^CONSTANT Seq <- BoundedSeq/d" PortRefinesOriginal.cfg'

[[ $failures -eq 0 ]] || { echo "$failures planted mistakes matched"; exit 1; }
