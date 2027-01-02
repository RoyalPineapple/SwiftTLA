---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MCMajority

P == INSTANCE Port
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!Correct <=> Correct) /\ (P!Inv <=> Inv)

====
