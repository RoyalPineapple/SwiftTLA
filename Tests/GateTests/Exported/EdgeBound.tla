---- MODULE EdgeBound ----
EXTENDS Integers

VARIABLE count

Init == count = 0

add(amount) ==
    /\ count < 4
    /\ count' = count + amount

Next == \E amount \in 1..2 : add(amount)

Spec == Init /\ [][Next]_count

canReachTwo == count = 2

canReachTwo_unreached == ~canReachTwo

canReachFour == count = 4

canReachFour_unreached == ~canReachFour

canReachFive == count = 5

canReachFive_unreached == ~canReachFive

smallStep == count' <= count + 1 /\ count' <= 2

TypeOK == count \in Int
====
