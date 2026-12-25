---- MODULE UpDown ----
EXTENDS Integers

VARIABLES x, position

vars == <<x, position>>

Init ==
    /\ x = 0
    /\ position = "up"

up ==
    /\ position = "up"
    /\ x' = 1
    /\ position' = "down"

down ==
    /\ position = "down"
    /\ x' = 0
    /\ position' = "up"

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ up
    \/ down
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(up \/ down)

TypeOK ==
    /\ x \in Int
    /\ position \in {"up", "down", "Done"}
====
