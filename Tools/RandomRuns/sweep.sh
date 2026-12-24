#!/bin/bash
# sweep.sh <plant> <budget> <depth> <seeds> <parallel> -> lines in results/sweep-<plant>.txt
B=${BENCH:-.build/release/Bench}
mkdir -p ${OUT:-results}
plant=$1; budget=$2; depth=$3; seeds=$4; par=$5
for picker in uniform swarm steered; do for s in $(seq 1 $seeds); do echo "$picker $s"; done; done | \
  xargs -P $par -n 2 sh -c "$B random bgrh $plant \$0 \$1 $budget $depth" >> ${OUT:-results}/sweep-$plant.txt
