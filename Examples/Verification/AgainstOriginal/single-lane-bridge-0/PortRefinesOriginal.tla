---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE MC
ASSUME PrintT(<<"SameConstants", [Bridge |-> Bridge, CarsLeft |-> CarsLeft, CarsRight |-> CarsRight, Positions |-> Positions]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (Invariants <=> O!Invariants)
SameActions == [][(EnterBridge <=> O!EnterBridge) /\ (\A p \in cars : MoveInsideBridge(p) <=> O!MoveInsideBridge(p))]_<<Location, WaitingBeforeBridge>>
====
