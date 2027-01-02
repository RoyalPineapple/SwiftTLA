---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MCMajority, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [A |-> A, B |-> B, C |-> C, bound |-> bound]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!Correct <=> Correct) /\ (P!Inv <=> Inv)

====
