---- MODULE BadChoice ----
EXTENDS Integers

VARIABLE value

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

Init == value = 0

divide == \E divisor \in {0, 1} : value' = SwiftDiv(1, divisor)

divide_defined == \A divisor \in {0, 1} : divisor /= 0

Next == divide

Spec == Init /\ [][Next]_value

TypeOK == value \in Int
====
