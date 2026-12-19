---- MODULE LiftUnfair ----
EXTENDS Integers

VARIABLES floor, called

vars == <<floor, called>>

Init ==
    /\ floor = 0
    /\ called = FALSE

call ==
    /\ floor = 0
    /\ called' = TRUE
    /\ UNCHANGED floor

move ==
    /\ called
    /\ floor' = 1
    /\ called' = FALSE

Next ==
    \/ call
    \/ move

Spec == Init /\ [][Next]_vars

theCallIsServed == called ~> floor = 1

TypeOK ==
    /\ floor \in Int
    /\ called \in BOOLEAN
====
