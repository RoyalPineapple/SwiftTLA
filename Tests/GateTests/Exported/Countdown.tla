---- MODULE Countdown ----
EXTENDS Integers

VARIABLES left, rung, position

vars == <<left, rung, position>>

Init ==
    /\ left = 3
    /\ rung = FALSE
    /\ position = "tick"

tick ==
    /\ position = "tick"
    /\ IF left > 0 THEN left' = left - 1 /\ position' = "tick" /\ UNCHANGED rung ELSE position' = "ring" /\ UNCHANGED <<left, rung>>

ring ==
    /\ position = "ring"
    /\ rung' = TRUE
    /\ position' = "finished"
    /\ UNCHANGED left

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ tick
    \/ ring
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(tick) /\ WF_vars(ring)

ringsOnlyAtZero == ~rung \/ left = 0

ringsAtLast == <>rung

TypeOK ==
    /\ left \in Int
    /\ rung \in BOOLEAN
    /\ position \in {"tick", "ring", "finished"}
====
