---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port
O == INSTANCE MCTwoPhase
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (Inv <=> O!Inv)
SameActions == [][(ConsumerStep <=> O!ConsumerStep) /\ (ProducerStep <=> O!ProducerStep)]_<<c, p, x>>
====
