---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MC, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [N |-> N]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == spec_129269484699017000
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED PlaceQueen)
SameClaims == (P!TypeInvariant <=> TypeInvariant) /\ (P!Invariant <=> Invariant) /\ (P!NoSolutions <=> NoSolutions)
SameActions == [][(P!PlaceQueen <=> PlaceQueen)]_<<sols, todo>>
====
