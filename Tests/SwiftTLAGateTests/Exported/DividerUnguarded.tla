---- MODULE DividerUnguarded ----
EXTENDS Integers

VARIABLES count, last

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

SwiftRem(a, b) == a - b * SwiftDiv(a, b)

vars == <<count, last>>

Init ==
    /\ count = 7
    /\ last = 0

divide(by) ==
    /\ count' = SwiftDiv(count, by)
    /\ last' = SwiftRem(count, by)

divide_defined == \A by \in -2..2 : by /= 0 /\ by /= 0

Next == \E by \in -2..2 : divide(by)

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ count \in Int
    /\ last \in Int
====
