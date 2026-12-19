---- MODULE ThermostatUnguarded ----
EXTENDS Integers

VARIABLE changes

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

SwiftRem(a, b) == a - b * SwiftDiv(a, b)

share(total) == SwiftDiv(total, changes)

share_defined(total) == changes /= 0

Init == changes = 0

bump ==
    /\ changes < 2
    /\ changes' = changes + 1

Next == bump

Spec == Init /\ [][Next]_changes

shareIsOne_defined == share_defined(changes)

shareIsOne == share(changes) = 1

TypeOK == changes \in Int
====
