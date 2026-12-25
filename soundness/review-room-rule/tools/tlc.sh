#!/bin/bash
# usage: tlc.sh <outdir> <probe> [extra cfg lines...] ; runs TLC on <outdir>/<probe> with its cfg (respecting CHECK_DEADLOCK)
OUT=$1; P=$2; shift 2
cd /home/user/review-room-rule/$OUT/$P || exit 1
cfg=$P.cfg; tag=cfg
if [ $# -gt 0 ]; then cfg=$P.x.cfg; tag=x; grep -v DEADLOCK $P.cfg > $cfg; for l in "$@"; do echo "$l" >> $cfg; done; fi
timeout 300 java -XX:+UseParallelGC -Xmx2g -cp /home/user/review-room-rule/tla2tools.jar tlc2.TLC -workers 1 -metadir /tmp/rr-$P-$$ -config $cfg $P.tla > tlc.$tag.out 2>&1
rm -rf /tmp/rr-$P-$$
r=$(grep -E "^Error: (Invariant .* is violated|Deadlock reached)|^Model checking completed. No error|Error: Temporal|Error: Action property" tlc.$tag.out | head -1)
d=$(grep -E "Error: The behavior up to this point" -c tlc.$tag.out)
st=$(grep -E "distinct states found" tlc.$tag.out | tail -1 | sed -E 's/.* ([0-9]+) distinct states found.*/\1/')
depth=$(grep -cE "^State [0-9]+:" tlc.$tag.out)
t=$(grep -E "^Finished in" tlc.$tag.out | sed 's/Finished in //;s/ at.*//')
[ -z "$r" ] && r=$(grep -E "^Error|Exception" tlc.$tag.out | head -2 | tr '\n' ' ')
echo "$P [$tag]: $r | states=$st trace=$depth time=$t"
