---- MODULE Bounded ----
EXTENDS Checker
Inside == Len(explore.targets) <= 0 /\ visits <= 1
NoStart == explore.phase = "idle"
NoScope == Len(acceptsFinite) = 0
NoMoveScope == ~checksMoves
NoFailedReceipt == Len(boundaryVisit) = 0 \/ boundaryVisit[1] = 0
NoReplay == ~replay.replaying
====
