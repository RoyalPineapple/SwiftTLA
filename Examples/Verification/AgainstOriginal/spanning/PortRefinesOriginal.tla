---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, SpanningMap
OPrnt == [i \in DOMAIN prnt |-> ParentToOriginal(prnt[i], NoPrnt)]
OMsg == {MessageToOriginal(m) : m \in msg}
O == INSTANCE MC_spanning WITH prnt <- OPrnt, rpt <- rpt, msg <- OMsg, nbrs <- NeighborsToOriginal(neighbors)
\* The original's configuration, in the port's constants.
ASSUME Proc = {1, 2, 3} /\ root = 1 /\ NeighborsToOriginal(neighbors) = O!Neighbors
\* Safety only: TLC cannot work out ENABLED through a mapping, so fairness is not compared here.
OriginalSafety == O!Init /\ [][O!Next]_O!vars
RoundTrip == /\ [i \in DOMAIN OPrnt |-> ParentToPort(OPrnt[i], NoPrnt)] = prnt
             /\ {MessageToPort(m) : m \in OMsg} = msg
SameClaims == (TypeOK <=> O!TypeOK) /\ (SntMsg <=> O!SntMsg)
====
