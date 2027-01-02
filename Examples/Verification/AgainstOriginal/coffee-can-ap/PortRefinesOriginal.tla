---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port
O == INSTANCE APCoffeeCan
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeInvariant <=> O!TypeInvariant)
SameActions == [][(PickDifferentColor <=> O!PickDifferentColor) /\ (PickSameColorBlack <=> O!PickSameColorBlack) /\ (PickSameColorWhite <=> O!PickSameColorWhite) /\ (Termination <=> O!Termination)]_<<can>>
====
