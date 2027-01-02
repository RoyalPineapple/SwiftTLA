---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE APCoffeeCan
ASSUME PrintT(<<"SameConstants", [MaxBeanCount |-> MaxBeanCount]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeInvariant <=> O!TypeInvariant)
SameActions == [][(PickDifferentColor <=> O!PickDifferentColor) /\ (PickSameColorBlack <=> O!PickSameColorBlack) /\ (PickSameColorWhite <=> O!PickSameColorWhite) /\ (Termination <=> O!Termination)]_<<can>>
====
