#!/bin/bash
# usage: room.sh <outdir> <probe>
OUT=$1; P=$2
cd /home/user/review-room-rule/$OUT/$P || exit 1
J="java -XX:+UseParallelGC -Xmx2g -cp /home/user/review-room-rule/tla2tools.jar tlc2.TLC -workers 1"
summ() { r=$(grep -E "^Error: (Invariant .* is violated|Deadlock reached|Action property .* is violated)|^Model checking completed. No error|^Error: Temporal properties were violated" $1 | head -1); [ -z "$r" ] && r=$(grep -E "^Error|Exception" $1 | head -2 | tr '\n' ' '); st=$(grep -E "distinct states found" $1 | tail -1 | sed -E 's/.* ([0-9]+) distinct states found.*/\1/'); tr=$(grep -cE "^State [0-9]+:" $1); t=$(grep -E "^Finished in" $1 | sed 's/Finished in //;s/ at.*//'); echo "$r | states=$st trace=$tr time=$t"; }
m=/tmp/rr-$P-$$
$J -metadir $m.1 -config RoomDef_$P.cfg RoomDef_$P.tla > room.def.out 2>&1; echo "$P rule-as-invariant: $(summ room.def.out)"
$J -metadir $m.2 -config RoomChk_$P.cfg RoomDef_$P.tla > room.chk.out 2>&1; echo "$P SameRule+RoomBlocks+StaysStuck: $(summ room.chk.out)"
$J -metadir $m.3 -config RoomExp_$P.cfg RoomDef_$P.tla > room.exp.out 2>&1; echo "$P RoomExplains: $(summ room.exp.out)"
$J -metadir $m.4 -config RoomG_$P.cfg -dump dot g RoomG_$P.tla > room.g.out 2>&1; echo "$P graph: $(python3 -I /home/user/review-room-rule/tools/graph.py g.dot 2>&1 | tr '\n' ' ')"
rm -rf $m.1 $m.2 $m.3 $m.4
