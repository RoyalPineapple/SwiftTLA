---- MODULE M_Sink ----

VARIABLE k

Init == k = FALSE

ring == k' = (~k)

Next == ring

Spec == Init /\ [][Next]_k

TypeOK == k \in BOOLEAN
====
