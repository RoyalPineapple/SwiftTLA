---- MODULE DetailedSwitch ----
EXTENDS Integers, Sequences

VARIABLES uses, requestedEffects

vars == <<uses, requestedEffects>>

Init ==
    /\ uses = 0
    /\ requestedEffects = <<>>

light ==
    /\ uses = 0
    /\ uses' = uses + 1
    /\ requestedEffects' = Append(<<>>, [lit |-> <<>>])

Next == light

Spec == Init /\ [][Next]_vars

simple_target == INSTANCE SimpleSwitch WITH on <- uses > 0, requestedEffects <- requestedEffects

simple == simple_target!Spec

TypeOK ==
    /\ uses \in Int
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"lit"} THEN requestedEffects[position].lit = <<>> ELSE FALSE)
====
