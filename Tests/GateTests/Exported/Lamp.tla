---- MODULE Lamp ----

VARIABLE on

Init == on = FALSE

light ==
    /\ ~on
    /\ on' = TRUE

Next == light

Spec == Init /\ [][Next]_on

TypeOK == on \in BOOLEAN
====
