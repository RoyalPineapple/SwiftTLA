---- MODULE ZZTwo ----
EXTENDS Integers

CONSTANTS high, low, mid

VARIABLES a, b, c

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a_, b_) == IF (a_ < 0) = (b_ < 0) THEN SwiftAbs(a_) \div SwiftAbs(b_) ELSE -SwiftAbs(a_) \div SwiftAbs(b_)

vars == <<a, b, c>>

Init ==
    /\ a = [last |-> low, count |-> 0]
    /\ b = [last |-> low, count |-> 0]
    /\ c = [yes |-> 0]

goA == LET k == 0 IN a.count < 2 /\ (LET __write == [a EXCEPT !.count = a.count + 1] IN LET argument == SwiftDiv(6, 1 - k) IN \E v \in {low, mid, high} : a' = [__write EXCEPT !.last = v] /\ UNCHANGED <<b, c>>)

goA_defined == LET k == 0 IN a.count < 2 => (LET __write == [a EXCEPT !.count = a.count + 1] IN 1 - k /= 0)

goB == LET k2 == 2 IN b.count < 2 /\ (LET __write2 == [b EXCEPT !.count = b.count + 1] IN LET argument2 == SwiftDiv(6, 1 - k2) IN \E v2 \in {low, mid, high} : b' = [__write2 EXCEPT !.last = v2] /\ UNCHANGED <<a, c>>)

goB_defined == LET k2 == 2 IN b.count < 2 => (LET __write2 == [b EXCEPT !.count = b.count + 1] IN 1 - k2 /= 0)

goC ==
    /\ c.yes < 1
    /\ LET argument3 == c.yes IN \E each \in {FALSE, TRUE} : IF each THEN c' = [c EXCEPT !.yes = c.yes + 1] /\ UNCHANGED <<a, b>> ELSE UNCHANGED <<a, b, c>>

Next ==
    \/ goA
    \/ goB
    \/ goC

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ a \in [last: {low, mid, high}, count: Int]
    /\ b \in [last: {low, mid, high}, count: Int]
    /\ c \in [yes: Int]
====
