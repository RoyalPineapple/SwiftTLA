---- MODULE Counter ----
EXTENDS Integers

VARIABLE count

limit == 5

Init == count = 0

add(amount) ==
    /\ count + amount <= limit
    /\ count' = count + amount

Next == \E amount \in 1..3 : add(amount)

Spec == Init /\ [][Next]_count

bounded == count <= limit

TypeOK == count \in Int
====
