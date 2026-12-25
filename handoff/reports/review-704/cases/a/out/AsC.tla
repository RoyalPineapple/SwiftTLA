---- MODULE AsC ----
EXTENDS Integers

VARIABLE a

Init == a = 0

bump ==
    /\ a < 3
    /\ a' = a + 1

bump_defined == a < 3 => a + 1 < 2

Next == bump

Spec == Init /\ [][Next]_a

TypeOK == a \in Int
====
