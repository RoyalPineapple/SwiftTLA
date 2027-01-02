---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS MC_spanning, SpanningMap
CONSTANTS NoPrnt_, idle, report, send   \* the port's own model values
PPrnt == [i \in DOMAIN prnt |-> ParentToPort(prnt[i], NoPrnt)]
PMsg == {MessageToPort(m) : m \in msg}
PNeighbors == NeighborsToPort(nbrs, Proc)
P == INSTANCE Port WITH prnt <- PPrnt, rpt <- rpt, msg <- PMsg, neighbors <- PNeighbors
ASSUME NeighborsToOriginal(PNeighbors) = nbrs
\* Safety only: TLC cannot work out ENABLED through a mapping, so fairness is not compared here.
PortSafety == P!Init /\ [][P!Next2]_P!vars
RoundTrip == /\ [i \in DOMAIN PPrnt |-> ParentToOriginal(PPrnt[i], NoPrnt)] = prnt
             /\ {MessageToOriginal(m) : m \in PMsg} = msg
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!SntMsg <=> SntMsg)
====
