---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APHourClock2, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", <<>>>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == HC2
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED HCnxt2)
SameClaims == (P!HCini <=> HCini)
SameActions == [][(P!HCnxt2 <=> HCnxt2)]_<<hr>>
====
