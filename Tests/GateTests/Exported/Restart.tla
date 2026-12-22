---- MODULE Restart ----
EXTENDS Integers

VARIABLE nowServing

Init == nowServing = 0

callNext == IF nowServing = 3 THEN nowServing' = 0 ELSE nowServing' = nowServing + 1

Next == callNext

Spec == Init /\ [][Next]_nowServing

servesInOrder == [][nowServing' >= nowServing]_nowServing

TypeOK == nowServing \in Int
====
