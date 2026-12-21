---- MODULE SharedCounter ----
EXTENDS Integers

VARIABLE count

Counts_plusOne(value) == value + 1

Counts_next(value) == Counts_plusOne(value)

Limits_canCount(value, limit) == Counts_next(value) <= limit

Init == count = 0

advance ==
    /\ Limits_canCount(count, 3)
    /\ count' = Counts_next(count)

Next == advance

Spec == Init /\ [][Next]_count

staysInRange == count <= 3

TypeOK == count \in Int
====
