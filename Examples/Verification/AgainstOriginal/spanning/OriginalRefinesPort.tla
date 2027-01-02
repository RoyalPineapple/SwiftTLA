---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS MC_spanning, SpanningMap, TLC
CONSTANTS NoPrnt_, idle, report, send   \* the port's own model values
PPrnt == [i \in DOMAIN prnt |-> ParentToPort(prnt[i], NoPrnt)]
PMsg == {MessageToPort(m) : m \in msg}
PNeighbors == NeighborsToPort(nbrs, Proc)
P == INSTANCE Port WITH prnt <- PPrnt, rpt <- rpt, msg <- PMsg, neighbors <- PNeighbors
ASSUME NeighborsToOriginal(PNeighbors) = nbrs
ASSUME PrintT(<<"SameConstants", [NoPrnt |-> NoPrnt, Proc |-> Proc, nbrs |-> nbrs, root |-> root]>>) /\ PrintT("SameConstantsEnd")
\* TLC cannot work out ENABLED through a mapping, so the port's steps and its fairness are checked apart.
PortSafety == P!Init /\ [][P!Next2]_P!vars
\* The port's weak fairness, read as in PortRefinesOriginal. The runner fails unless the export's Spec is still this one:
\* PortSpec: Spec == Init /\ [][Next2]_vars /\ WF_vars(Next2)
\* A must be part of the running side's Next: a step outside it would read as never enabled.
PWF(A) == <>[](ENABLED (Next /\ <<A>>_P!vars)) => []<><<A>>_P!vars
PortFairness == PWF(P!Next2)
RoundTrip == /\ [i \in DOMAIN PPrnt |-> ParentToOriginal(PPrnt[i], NoPrnt)] = prnt
             /\ {MessageToOriginal(m) : m \in PMsg} = msg
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!SntMsg <=> SntMsg)
====
