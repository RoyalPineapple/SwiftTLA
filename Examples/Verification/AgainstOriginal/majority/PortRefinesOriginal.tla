---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE MCMajority
ASSUME PrintT(<<"SameConstants", [A |-> A, B |-> B, C |-> C, bound |-> bound]>>) /\ PrintT("SameConstantsEnd")
BoundedSeq(a0) == O!BoundedSeq(a0)
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (Correct <=> O!Correct) /\ (Inv <=> O!Inv)

====
