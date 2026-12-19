---- MODULE ParcelUnguarded ----
EXTENDS Integers

VARIABLES weight, paid

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

vars == <<weight, paid>>

each == LET total == paid + 1 IN SwiftDiv(total, weight)

each_defined == LET total == paid + 1 IN weight /= 0

Init ==
    /\ weight = 0
    /\ paid = 0

pay ==
    /\ paid < 2
    /\ paid' = paid + 1
    /\ UNCHANGED weight

Next == pay

Spec == Init /\ [][Next]_vars

eachIsSmall_defined == each_defined

eachIsSmall == each <= 3

TypeOK ==
    /\ weight \in Int
    /\ paid \in Int
====
