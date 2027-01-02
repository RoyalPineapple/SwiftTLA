---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, SpanningMap, TLC
OPrnt == [i \in DOMAIN prnt |-> ParentToOriginal(prnt[i], NoPrnt)]
OMsg == {MessageToOriginal(m) : m \in msg}
O == INSTANCE MC_spanning WITH prnt <- OPrnt, rpt <- rpt, msg <- OMsg, nbrs <- NeighborsToOriginal(neighbors)
ASSUME PrintT(<<"SameConstants", [NoPrnt |-> NoPrnt, Proc |-> Proc, nbrs |-> NeighborsToOriginal(neighbors), root |-> root]>>) /\ PrintT("SameConstantsEnd")
\* TLC cannot work out ENABLED through a mapping, so the original's steps and its fairness are checked apart.
OriginalSafety == O!Init /\ [][O!Next]_O!vars
\* The original's weak fairness, with "the original's step is enabled" read as "some port step is that step". The two
\* agree on every reachable state because OriginalRefinesPort shows each original step is a port step.
\* A must be part of the running side's Next: a step outside it would read as never enabled.
OWF(A) == <>[](ENABLED (Next2 /\ <<A>>_O!vars)) => []<><<A>>_O!vars
\* spanning.tla's Spec writes its fairness on Next's body, spelt out again.
OriginalFairness == OWF(O!Next)
RoundTrip == /\ [i \in DOMAIN OPrnt |-> ParentToPort(OPrnt[i], NoPrnt)] = prnt
             /\ {MessageToPort(m) : m \in OMsg} = msg
SameClaims == (TypeOK <=> O!TypeOK) /\ (SntMsg <=> O!SntMsg)
====
