---- MODULE ZZPing ----
EXTENDS Integers

VARIABLE n

Init == n = 0

ping == UNCHANGED n

bump ==
    /\ n < 1
    /\ n' = n + 1

Next ==
    \/ ping
    \/ bump

Spec == Init /\ [][Next]_n

TypeOK == n \in Int
====
