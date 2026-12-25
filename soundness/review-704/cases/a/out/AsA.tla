---- MODULE AsA ----
EXTENDS Integers

VARIABLES a, p, position

vars == <<a, p, position>>

Init ==
    /\ a = 0
    /\ p = 0
    /\ position = "walk"

bump ==
    /\ a < 3
    /\ a' = a + 1
    /\ UNCHANGED <<p, position>>

bump_defined == a < 3 => a + 1 < 2

walk ==
    /\ position = "walk"
    /\ IF p = 3 THEN position' = "Done" /\ UNCHANGED <<a, p>> ELSE p' = p + 1 /\ position' = "walk" /\ UNCHANGED a

walk_defined == position = "walk" => p = 3 \/ p + 1 < 3

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ bump
    \/ walk
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(walk)

TypeOK ==
    /\ a \in Int
    /\ p \in Int
    /\ position \in {"walk", "Done"}
====
