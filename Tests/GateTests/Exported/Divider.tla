---- MODULE Divider ----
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
    /\ by /= 0 /\ SwiftDiv(count, by) > -10
    /\ count' = SwiftDiv(count, by)
    /\ last' = SwiftRem(count, by)

divide_defined == \A by \in -2..2 : (by /= 0 => by /= 0) /\ (by /= 0 /\ SwiftDiv(count, by) > -10 => by /= 0 /\ by /= 0)

Next == \E by \in -2..2 : divide(by)

Spec == Init /\ [][Next]_vars

truncates_defined == 2 /= 0 /\ (SwiftDiv(-7, 2) = -3 => 2 /= 0) /\ (SwiftDiv(-7, 2) = -3 /\ SwiftRem(-7, 2) = -1 => -2 /= 0) /\ (SwiftDiv(-7, 2) = -3 /\ SwiftRem(-7, 2) = -1 /\ SwiftDiv(7, -2) = -3 => -2 /= 0) /\ count = count

truncates == SwiftDiv(-7, 2) = -3 /\ SwiftRem(-7, 2) = -1 /\ SwiftDiv(7, -2) = -3 /\ SwiftRem(7, -2) = 1 /\ count = count

TypeOK ==
    /\ count \in Int
    /\ last \in Int
====
