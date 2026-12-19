---- MODULE SeatsAmbiguous ----
EXTENDS FiniteSets, Integers

CONSTANT None

VARIABLES free, holder

vars == <<free, holder>>

Init ==
    /\ free = 1..3
    /\ holder = None

take ==
    /\ holder = None
    /\ holder' = (CHOOSE each \in free : each >= 1)
    /\ UNCHANGED free

take_defined == holder = None => Cardinality({each \in free : each >= 1}) = 1

Next == take

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ free \in SUBSET Int
    /\ holder \in Int \union {None}
====
