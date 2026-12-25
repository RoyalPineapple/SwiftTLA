#!/bin/bash
# usage: export.sh <exporter> <outdir> probes...
EX=$1; OUT=$2; shift 2
cd /home/user/review-room-rule
for p in "$@"; do
  rm -rf in/$p; mkdir -p in/$p; cp models/Common.swift models/$p.swift in/$p/
  case $p in *Busy*) cp models/Busy.swift in/$p/;; esac
  cop=""
  case $p in
    C_PingT|C_Ping|C_Cond|C_Remove|C_PingOnce) cop="--copies ms=2";;
    C_Target) cop="--copies ms=1 --copies ys=1";;
    C_BusyOnce|C_BusyForever) cop="--copies ms=1";;
    C_Drain) cop="--copies xs=1 --copies ys=1";;
    C_Tri|C_Starve) cop="--copies xs=1 --copies ys=1 --copies zs=1";;
    O_CPingT) cop="--copies p.ms=2 --copies ms=2";;
  esac
  rm -rf $OUT/$p
  echo "== $p"; $EX $cop --output $OUT/$p in/$p 2>&1 | grep -v "^$" | head -6
  ls $OUT/$p 2>/dev/null | grep -c "^$p.tla" | sed 's/^/exported /'
done
