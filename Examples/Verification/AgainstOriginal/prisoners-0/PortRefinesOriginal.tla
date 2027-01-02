---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE Prisoners
ASSUME PrintT(<<"SameConstants", [Counter |-> Counter, Prisoner |-> Prisoner]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (CountInvariant <=> O!CountInvariant)
SameActions == [][(CounterStep <=> O!CounterStep) /\ (\A p \in otherPrisoners : NonCounterStep(p) <=> O!NonCounterStep(p))]_<<count, switchAUp, switchBUp, timesSwitched>>
====
