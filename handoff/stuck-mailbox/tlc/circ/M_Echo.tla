---- MODULE M_Echo ----
EXTENDS Integers, Sequences

VARIABLES rung, requestedEffects

vars == <<rung, requestedEffects>>

Init ==
    /\ rung = FALSE
    /\ requestedEffects = <<>>

ring ==
    /\ rung' = TRUE
    /\ requestedEffects' = Append(<<>>, [done |-> <<>>])

Next == ring

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ rung \in BOOLEAN
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"done"} THEN requestedEffects[position].done = <<>> ELSE FALSE)
====
