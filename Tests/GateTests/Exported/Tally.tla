---- MODULE Tally ----
EXTENDS Integers

CONSTANT limit

VARIABLE count

Init == count = 0

increment ==
    /\ count < limit
    /\ count' = count + 1

Next == increment

Spec == Init /\ [][Next]_count /\ WF_count(increment)

TypeOK == count \in Int
====
