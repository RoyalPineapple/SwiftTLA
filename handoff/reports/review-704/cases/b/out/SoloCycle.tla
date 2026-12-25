---- MODULE SoloCycle ----
EXTENDS Integers

VARIABLES x, n, position

vars == <<x, n, position>>

Init ==
    /\ x = 0
    /\ n = 0
    /\ position = "up"

press ==
    /\ n < 1
    /\ n' = n + 1
    /\ UNCHANGED <<x, position>>

up ==
    /\ position = "up"
    /\ x' = 1
    /\ position' = "down"
    /\ UNCHANGED n

down ==
    /\ position = "down"
    /\ x' = 0
    /\ position' = "up"
    /\ UNCHANGED n

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ press
    \/ up
    \/ down
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(up \/ down)

TypeOK ==
    /\ x \in Int
    /\ n \in Int
    /\ position \in {"up", "down", "Done"}
====
