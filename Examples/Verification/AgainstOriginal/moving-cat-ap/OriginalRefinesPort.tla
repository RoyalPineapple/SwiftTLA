---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APCat, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Number_Of_Boxes |-> Number_Of_Boxes]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK)

====
