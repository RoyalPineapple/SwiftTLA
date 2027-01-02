---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE MCDieHarder
ASSUME PrintT(<<"SameConstants", [Capacity |-> Capacity, Goal |-> Goal, Jug |-> Jug]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (NotSolved <=> O!NotSolved)
SameActions == [][(\A p \in Jug : EmptyJug(p) <=> O!EmptyJug(p))]_<<contents>>
====
