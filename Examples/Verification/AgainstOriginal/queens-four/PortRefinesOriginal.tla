---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port
O == INSTANCE MC
OriginalSpec == O!spec_129269484699017000
SameEnabled == (ENABLED Next) <=> (ENABLED O!PlaceQueen)
SameClaims == (TypeInvariant <=> O!TypeInvariant) /\ (Invariant <=> O!Invariant) /\ (NoSolutions <=> O!NoSolutions)
SameActions == [][(PlaceQueen <=> O!PlaceQueen)]_<<sols, todo>>
====
