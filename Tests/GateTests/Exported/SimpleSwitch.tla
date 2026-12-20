---- MODULE SimpleSwitch ----
EXTENDS Sequences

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
    /\ \A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"lit"} THEN requestedEffects[position].lit = <<>> ELSE FALSE
====
