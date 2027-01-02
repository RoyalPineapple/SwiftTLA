---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APMissionariesAndCannibals, TLC
CONSTANTS c1, c2, c3, m1, m2, m3
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Cannibals |-> Cannibals, Missionaries |-> Missionaries]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Init /\ [][Next]_<<bank_of_boat, who_is_on_bank>>
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!Solution <=> Solution)

====
