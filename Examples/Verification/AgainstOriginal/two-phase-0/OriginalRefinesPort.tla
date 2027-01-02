---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS MCTwoPhase, TLC

P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", <<>>>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!Inv <=> Inv)
SameActions == [][(P!ConsumerStep <=> ConsumerStep) /\ (P!ProducerStep <=> ProducerStep)]_<<c, p, x>>
====
