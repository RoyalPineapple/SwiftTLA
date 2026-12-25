---- MODULE SoloCounter ----
EXTENDS Integers

VARIABLES value, pokes, position

vars == <<value, pokes, position>>

Init ==
    /\ value = 0
    /\ pokes = 0
    /\ position = "advance"

poke ==
    /\ pokes < 2
    /\ pokes' = pokes + 1
    /\ UNCHANGED <<value, position>>

advance ==
    /\ position = "advance"
    /\ IF value = 3 THEN position' = "Done" /\ UNCHANGED <<value, pokes>> ELSE value' = value + 1 /\ position' = "advance" /\ UNCHANGED pokes

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ poke
    \/ advance
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(advance)

TypeOK ==
    /\ value \in Int
    /\ pokes \in Int
    /\ position \in {"advance", "Done"}
====
