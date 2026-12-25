---- MODULE TrappingRequestArgument ----
EXTENDS Integers

VARIABLE visits

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

Init == visits = 0

visit ==
    /\ visits < 2
    /\ LET argument == SwiftDiv(10, 2 - (visits + 1)) IN visits' = visits + 1

visit_defined == visits < 2 => 2 - (visits + 1) /= 0

Next == visit

Spec == Init /\ [][Next]_visits

TypeOK == visits \in Int
====
