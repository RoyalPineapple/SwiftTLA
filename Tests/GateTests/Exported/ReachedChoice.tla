---- MODULE ReachedChoice ----
EXTENDS Integers, Sequences

VARIABLES ready, choices, count

vars == <<ready, choices, count>>

Init ==
    /\ ready = FALSE
    /\ choices = <<>>
    /\ count = 0

prepare(populated) ==
    /\ ~ready /\ count = 0
    /\ IF populated THEN ready' = TRUE /\ choices' = <<FALSE, TRUE>> /\ UNCHANGED count ELSE ready' = TRUE /\ UNCHANGED <<choices, count>>

step ==
    /\ count = 0
    /\ IF ready THEN \E each \in {choices[i] : i \in DOMAIN choices} : IF each THEN count' = 1 /\ UNCHANGED <<ready, choices>> ELSE count' = 2 /\ UNCHANGED <<ready, choices>> ELSE count' = 2 /\ UNCHANGED <<ready, choices>>

Next ==
    \/ \E populated \in {FALSE, TRUE} : prepare(populated)
    \/ step

Spec == Init /\ [][Next]_vars

blockedWhenEmpty == ~ready \/ ~Len(choices) = 0 \/ count = 0

TypeOK ==
    /\ ready \in BOOLEAN
    /\ choices \in Seq(BOOLEAN)
    /\ count \in Int
====
