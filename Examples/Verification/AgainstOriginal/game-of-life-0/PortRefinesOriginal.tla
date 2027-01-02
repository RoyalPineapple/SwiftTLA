---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, GameOfLifeMap, TLC
OGrid == GridToOriginal(grid)
O == INSTANCE GameOfLife WITH grid <- OGrid
ASSUME PrintT(<<"SameConstants", [N |-> N]>>) /\ PrintT("SameConstantsEnd")
\* The original has no fairness, so its whole spec is compared.
OriginalSpec == O!Spec
RoundTrip == GridToPort(OGrid) = grid
SameClaims == TypeOK <=> O!TypeOK
====
