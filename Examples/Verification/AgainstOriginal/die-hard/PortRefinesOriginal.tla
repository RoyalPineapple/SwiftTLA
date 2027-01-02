---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE DieHard
ASSUME PrintT(<<"SameConstants", <<>>>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (NotSolved <=> O!NotSolved)
SameActions == [][(BigToSmall <=> O!BigToSmall) /\ (EmptyBigJug <=> O!EmptyBigJug) /\ (EmptySmallJug <=> O!EmptySmallJug) /\ (FillBigJug <=> O!FillBigJug) /\ (FillSmallJug <=> O!FillSmallJug) /\ (SmallToBig <=> O!SmallToBig)]_vars
====
