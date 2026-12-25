---- MODULE ZZOne ----
EXTENDS Integers

CONSTANT alone

VARIABLES a, b

vars == <<a, b>>

Init ==
    /\ a = 0
    /\ b = 0

step ==
    /\ a + b < 3
    /\ \E s \in {alone} : IF s = alone THEN LET __write == a + 1 IN \E each \in {FALSE, TRUE} : IF each THEN a' = __write /\ b' = b + 1 ELSE a' = __write + 1 /\ UNCHANGED b ELSE \E each \in {FALSE, TRUE} : IF each THEN b' = b + 1 /\ UNCHANGED a ELSE a' = a + 1 /\ UNCHANGED b

Next == step

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ a \in Int
    /\ b \in Int
====
