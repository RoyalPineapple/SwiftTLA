---- MODULE MissingRead ----
EXTENDS Integers

VARIABLES scores, result

vars == <<scores, result>>

Init ==
    /\ scores = [each \in 1..2 |-> each * 10]
    /\ result = 0

read ==
    /\ result' = scores[3]
    /\ UNCHANGED scores

read_defined == 3 \in DOMAIN scores

Next == read

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ \A key \in DOMAIN scores : key \in Int /\ scores[key] \in Int
    /\ result \in Int
====
