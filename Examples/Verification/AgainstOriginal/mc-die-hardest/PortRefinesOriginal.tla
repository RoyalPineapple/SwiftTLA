---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE MCDieHardest
ASSUME PrintT(<<"SameConstants", [Capacities |-> Capacities, Goal |-> Goal]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!NextInterleaved)
SameClaims == (NotSolved <=> O!NotSolved)
SameActions == [][(NextInterleaved <=> O!NextInterleaved)]_<<c1, c2, s1, s2>>
====
