---- MODULE Counter ----
EXTENDS Integers

VARIABLES count, steps

limit == 5

vars == <<count, steps>>

Init ==
    /\ count = 0
    /\ steps = 0

add(amount) ==
    /\ count + amount <= limit
    /\ IF count + amount = limit THEN count' = count + amount /\ steps' = 0 ELSE count' = count + amount /\ steps' = steps + 1

reset ==
    /\ count = limit
    /\ count' = 0
    /\ UNCHANGED steps

Next ==
    \/ \E amount \in 1..3 : add(amount)
    \/ reset

Spec == Init /\ [][Next]_vars /\ WF_vars(reset)

bounded == count <= limit

TypeOK ==
    /\ count \in Int
    /\ steps \in Int
====
