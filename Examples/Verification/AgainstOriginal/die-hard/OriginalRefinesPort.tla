---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS DieHard, TLC
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", <<>>>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!NotSolved <=> NotSolved)
SameActions == [][(P!BigToSmall <=> BigToSmall) /\ (P!EmptyBigJug <=> EmptyBigJug) /\ (P!EmptySmallJug <=> EmptySmallJug) /\ (P!FillBigJug <=> FillBigJug) /\ (P!FillSmallJug <=> FillSmallJug) /\ (P!SmallToBig <=> SmallToBig)]_P!vars
====
