---- MODULE ZZHolderArg ----
EXTENDS Integers

CONSTANTS high, low, mid

VARIABLES m, k

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

vars == <<m, k>>

Init ==
    /\ m = [last |-> low, count |-> 0]
    /\ k = 0

go == LET k2 == k IN m.count < 2 /\ (LET __write == [m EXCEPT !.count = m.count + 1] IN LET argument == SwiftDiv(6, 1 - k2) IN \E v \in {low, mid, high} : m' = [__write EXCEPT !.last = v] /\ k' = k + 1)

go_defined == LET k2 == k IN m.count < 2 => (LET __write == [m EXCEPT !.count = m.count + 1] IN 1 - k2 /= 0)

Next == go

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ m \in [last: {low, mid, high}, count: Int]
    /\ k \in Int
====
