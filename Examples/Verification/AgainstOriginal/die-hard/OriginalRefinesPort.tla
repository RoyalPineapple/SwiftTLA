---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS DieHard
P == INSTANCE Port
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!NotSolved <=> NotSolved)
SameActions == [][ /\ (P!FillSmallJug <=> FillSmallJug) /\ (P!FillBigJug <=> FillBigJug)
                   /\ (P!EmptySmallJug <=> EmptySmallJug) /\ (P!EmptyBigJug <=> EmptyBigJug)
                   /\ (P!SmallToBig <=> SmallToBig) /\ (P!BigToSmall <=> BigToSmall) ]_<<big, small>>
====
