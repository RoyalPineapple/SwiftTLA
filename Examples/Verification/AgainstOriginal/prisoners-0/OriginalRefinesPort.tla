---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS Prisoners, TLC
CONSTANTS Counter, p1, p2, p3, p4
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Counter |-> Counter, Prisoner |-> Prisoner]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!CountInvariant <=> CountInvariant)
SameActions == [][(P!CounterStep <=> CounterStep) /\ (\A p \in P!otherPrisoners : P!NonCounterStep(p) <=> NonCounterStep(p))]_<<count, switchAUp, switchBUp, timesSwitched>>
====
