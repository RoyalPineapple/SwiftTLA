---- MODULE GroupFairness ----
EXTENDS Integers

VARIABLE chosen

Init == chosen = 0

left ==
    /\ chosen = 0
    /\ chosen' = 1

right ==
    /\ chosen = 0
    /\ chosen' = 2

Next ==
    \/ left
    \/ right

hands ==
    \/ left
    \/ right

Spec == Init /\ [][Next]_chosen /\ WF_chosen(Next) /\ WF_chosen(hands)

chosenEventually == <>(chosen /= 0)

TypeOK == chosen \in Int
====
