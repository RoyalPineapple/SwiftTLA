---- MODULE SeatsUnavailable ----
EXTENDS Integers

CONSTANT None

VARIABLES free, holder

SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y

vars == <<free, holder>>

Init ==
    /\ free = 1..3
    /\ holder = None

take ==
    /\ holder' = SwiftMin({each \in free : each > 3})
    /\ UNCHANGED free

take_defined == {each \in free : each > 3} /= {}

Next == take

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ free \in SUBSET Int
    /\ holder \in Int \union {None}
====
