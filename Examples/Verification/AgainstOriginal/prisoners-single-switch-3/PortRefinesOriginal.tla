---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE Prisoner
ASSUME PrintT(<<"SameConstants", [Light_Unknown |-> Light_Unknown, Prisoner |-> Prisoner]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (VictoryOK <=> O!VictoryOK)
SameActions == [][(\A p \in Prisoner : WardenAction(p) <=> O!WardenAction(p))]_<<announced, count, has_visited, light, signalled>>
====
