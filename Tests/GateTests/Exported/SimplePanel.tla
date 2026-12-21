---- MODULE SimplePanel ----

VARIABLE lamp

Init == lamp = [on |-> FALSE]

light ==
    /\ ~lamp.on
    /\ lamp' = [lamp EXCEPT !.on = TRUE]

Next == light

Spec == Init /\ [][Next]_lamp

TypeOK == lamp \in [on: BOOLEAN]
====
