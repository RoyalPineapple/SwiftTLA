---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE APMissionariesAndCannibals
ASSUME PrintT(<<"SameConstants", [Cannibals |-> Cannibals, Missionaries |-> Missionaries]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Init /\ [][O!Next]_<<bank_of_boat, who_is_on_bank>>
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (Solution <=> O!Solution)

====
