---- MODULE DetailedPanel ----
EXTENDS Integers

VARIABLES lamp, uses

vars == <<lamp, uses>>

Init ==
    /\ lamp = [on |-> FALSE]
    /\ uses = 0

light ==
    /\ ~lamp.on
    /\ lamp' = [lamp EXCEPT !.on = TRUE]
    /\ uses' = uses + 1

Next == light

Spec == Init /\ [][Next]_vars

panel_target == INSTANCE SimplePanel WITH lamp <- lamp

panel == panel_target!Spec

TypeOK ==
    /\ lamp \in [on: BOOLEAN]
    /\ uses \in Int
====
