---- MODULE Job2 ----
EXTENDS Integers, Sequences

VARIABLES step, requestedEffects

vars == <<step, requestedEffects>>

Init ==
    /\ step = 0
    /\ requestedEffects = <<>>

go ==
    /\ step = 0
    /\ step' = 1
    /\ requestedEffects' = Append(<<>>, [began |-> <<>>])

stop ==
    /\ step = 1
    /\ step' = 2
    /\ requestedEffects' = Append(<<>>, [ended |-> <<>>])

Next ==
    \/ go
    \/ stop

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ step \in Int
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"began"} THEN requestedEffects[position].began = <<>> ELSE IF DOMAIN requestedEffects[position] = {"ended"} THEN requestedEffects[position].ended = <<>> ELSE FALSE)
====
