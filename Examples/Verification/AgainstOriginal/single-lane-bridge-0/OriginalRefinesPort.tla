---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MC

P == INSTANCE Port
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!Invariants <=> Invariants)
SameActions == [][(P!EnterBridge <=> EnterBridge) /\ (\A p \in P!cars : P!MoveInsideBridge(p) <=> MoveInsideBridge(p))]_<<Location, WaitingBeforeBridge>>
====
