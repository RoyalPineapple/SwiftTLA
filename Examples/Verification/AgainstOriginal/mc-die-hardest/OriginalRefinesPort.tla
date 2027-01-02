---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MCDieHardest, TLC
CONSTANTS empty, fill, pour
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Capacities |-> Capacities, Goal |-> Goal]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED NextInterleaved)
SameClaims == (P!NotSolved <=> NotSolved)
SameActions == [][(P!NextInterleaved <=> NextInterleaved)]_<<c1, c2, s1, s2>>
====
