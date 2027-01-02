---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APChannel, TLC
CONSTANTS d1, d2, d3
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Data |-> Data]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeInvariant <=> TypeInvariant)
SameActions == [][(P!Rcv <=> Rcv) /\ (\A p \in Data : P!Send(p) <=> Send(p))]_<<chan>>
====
