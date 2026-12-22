---- MODULE SimpleSwitch ----
EXTENDS Integers, Sequences

VARIABLES on, requestedEffects

vars == <<on, requestedEffects>>

Init ==
    /\ on = FALSE
    /\ requestedEffects = <<>>

light ==
    /\ ~on
    /\ on' = TRUE
    /\ requestedEffects' = Append(<<>>, [lit |-> <<>>])

Next == light

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ on \in BOOLEAN
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"lit"} THEN requestedEffects[position].lit = <<>> ELSE FALSE)
====
