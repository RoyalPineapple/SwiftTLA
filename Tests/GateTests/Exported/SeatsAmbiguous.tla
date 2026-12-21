---- MODULE SeatsAmbiguous ----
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
    /\ holder' = SwiftMin({each \in free : each >= 1})
    /\ UNCHANGED free

take_defined == holder = None => {each \in free : each >= 1} /= {}

Next == take

Spec == Init /\ [][Next]_vars

choseFirst == holder = None \/ holder = 1

TypeOK ==
    /\ free \in SUBSET Int
    /\ holder \in Int \union {None}
====
