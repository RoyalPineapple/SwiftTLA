---- MODULE Seats ----
EXTENDS Integers

CONSTANT None

VARIABLES free, holder

SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y

vars == <<free, holder>>

Init ==
    /\ free = 1..3
    /\ holder = None

take ==
    /\ holder = None
    /\ ~free = {}
    /\ LET pick == SwiftMin({seat \in free : \A other \in free : seat <= other}) IN free' = free \ {each \in free : each = pick} /\ holder' = pick

take_defined == holder = None => (~free = {} => {seat \in free : \A other \in free : seat <= other} /= {})

give == IF ~holder = None THEN LET seat2 == holder IN free' = free \union {each2 \in 1..3 : each2 = seat2} /\ holder' = None ELSE holder' = None /\ UNCHANGED free

give_defined == ~holder = None => holder /= None

Next ==
    \/ take
    \/ give

Spec == Init /\ [][Next]_vars

heldSeatIsNotFree_defined == holder = None \/ holder /= None

heldSeatIsNotFree == IF holder = None THEN TRUE ELSE ~holder \in free

TypeOK ==
    /\ free \in SUBSET Int
    /\ holder \in Int \union {None}
====
