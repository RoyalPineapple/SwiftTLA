---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APCoffeeCan

P == INSTANCE Port
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeInvariant <=> TypeInvariant)
SameActions == [][(P!PickDifferentColor <=> PickDifferentColor) /\ (P!PickSameColorBlack <=> PickSameColorBlack) /\ (P!PickSameColorWhite <=> PickSameColorWhite) /\ (P!Termination <=> Termination)]_<<can>>
====
