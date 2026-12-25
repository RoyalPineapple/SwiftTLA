---- MODULE Dial ----
EXTENDS Integers

VARIABLES v, n

vars == <<v, n>>

Init ==
    /\ v = 0
    /\ n = 0

set(to) ==
    /\ n < 3
    /\ v' = to
    /\ n' = n + 1

pick(k) ==
    /\ v < 8
    /\ v' = v + k
    /\ UNCHANGED n

Next ==
    \/ \E to \in 1..3 : set(to)
    \/ \E k \in {2, 5} : pick(k)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ v \in Int
    /\ n \in Int
====
