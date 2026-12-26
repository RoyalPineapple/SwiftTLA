---- MODULE CheckedChoice ----
EXTENDS Integers

VARIABLE value

Init == value = 0

choose == \E n \in 0..2 : n < 2 /\ n = 1 /\ value' = n

choose_defined == \A n \in 0..2 : n < 2

Next == choose

Spec == Init /\ [][Next]_value

TypeOK == value \in Int
====
