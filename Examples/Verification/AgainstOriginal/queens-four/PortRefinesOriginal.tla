---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE MC
ASSUME PrintT(<<"SameConstants", [N |-> N]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!spec_129269484699017000
SameEnabled == (ENABLED Next) <=> (ENABLED O!PlaceQueen)
SameClaims == (TypeInvariant <=> O!TypeInvariant) /\ (Invariant <=> O!Invariant) /\ (NoSolutions <=> O!NoSolutions)
SameActions == [][(PlaceQueen <=> O!PlaceQueen)]_<<sols, todo>>
====
