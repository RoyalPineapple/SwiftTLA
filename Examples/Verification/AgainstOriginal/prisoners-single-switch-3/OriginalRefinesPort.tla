---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS Prisoner, TLC
CONSTANTS Light_Unknown, Prisoner
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Light_Unknown |-> Light_Unknown, Prisoner |-> Prisoner]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!VictoryOK <=> VictoryOK)
SameActions == [][(\A p \in Prisoner : P!WardenAction(p) <=> WardenAction(p))]_<<announced, count, has_visited, light, signalled>>
====
