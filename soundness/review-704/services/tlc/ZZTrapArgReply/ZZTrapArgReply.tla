---- MODULE ZZTrapArgReply ----
EXTENDS Integers

VARIABLES n, seen

SwiftAbs(n_) == IF n_ < 0 THEN -n_ ELSE n_

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

vars == <<n, seen>>

Init ==
    /\ n = 0
    /\ seen = FALSE

go ==
    /\ n < 2
    /\ LET argument == SwiftDiv(10, 2 - (n + 1)) IN \E each \in {FALSE, TRUE} : IF each THEN n' = n + 1 /\ seen' = TRUE ELSE n' = n + 1 /\ UNCHANGED seen

go_defined == n < 2 => 2 - (n + 1) /= 0

Next == go

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ n \in Int
    /\ seen \in BOOLEAN
====
