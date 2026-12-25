---- MODULE Walker ----
EXTENDS Integers

VARIABLES s, position

vars == <<s, position>>

Init ==
    /\ s = 0
    /\ position = "a"

a ==
    /\ position = "a"
    /\ s' = 1
    /\ position' = "b"

b ==
    /\ position = "b"
    /\ s' = 2
    /\ position' = "Done"

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ a
    \/ b
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(a \/ b)

TypeOK ==
    /\ s \in Int
    /\ position \in {"a", "b", "Done"}
====
