---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MCDieHarder, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Capacity |-> Capacity, Goal |-> Goal, Jug |-> Jug]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!NotSolved <=> NotSolved)
SameActions == [][(\A p \in Jug : P!EmptyJug(p) <=> EmptyJug(p))]_<<contents>>
====
