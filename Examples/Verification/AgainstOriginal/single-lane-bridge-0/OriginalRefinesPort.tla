---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MC, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Bridge |-> Bridge, CarsLeft |-> CarsLeft, CarsRight |-> CarsRight, Positions |-> Positions]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!Invariants <=> Invariants)
SameActions == [][(P!EnterBridge <=> EnterBridge) /\ (\A p \in P!cars : P!MoveInsideBridge(p) <=> MoveInsideBridge(p))]_<<Location, WaitingBeforeBridge>>
====
