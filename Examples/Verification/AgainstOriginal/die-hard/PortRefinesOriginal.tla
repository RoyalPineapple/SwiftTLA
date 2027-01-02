---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port
O == INSTANCE DieHard
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (NotSolved <=> O!NotSolved)
SameActions == [][ /\ (FillSmallJug <=> O!FillSmallJug) /\ (FillBigJug <=> O!FillBigJug)
                   /\ (EmptySmallJug <=> O!EmptySmallJug) /\ (EmptyBigJug <=> O!EmptyBigJug)
                   /\ (SmallToBig <=> O!SmallToBig) /\ (BigToSmall <=> O!BigToSmall) ]_vars
====
