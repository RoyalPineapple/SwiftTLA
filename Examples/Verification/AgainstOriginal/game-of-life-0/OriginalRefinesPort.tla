---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS GameOfLife, GameOfLifeMap, TLC
PGrid == GridToPort(grid)
P == INSTANCE Port WITH grid <- PGrid
ASSUME PrintT(<<"SameConstants", [N |-> N]>>) /\ PrintT("SameConstantsEnd")
PortSpec == P!Spec
RoundTrip == GridToOriginal(PGrid) = grid
SameClaims == P!TypeOK <=> TypeOK
====
