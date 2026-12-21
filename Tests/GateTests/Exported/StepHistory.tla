---- MODULE StepHistory ----
EXTENDS Integers

VARIABLES value, ready

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

vars == <<value, ready>>

Init ==
    /\ value = 0
    /\ ready = FALSE

prepare ==
    /\ ~ready
    /\ ready' = TRUE
    /\ UNCHANGED value

advance ==
    /\ ready /\ value < 2
    /\ value' = value + 1
    /\ UNCHANGED ready

Next ==
    \/ prepare
    \/ advance

Spec == Init /\ [][Next]_vars

beginsEmpty == IF ~ready THEN [](value <= 2) ELSE []FALSE

increases_defined == [][value = value' \/ value' - value /= 0]_vars

increases == [][IF value = value' THEN TRUE ELSE SwiftDiv(2, value' - value) = 2]_vars

TypeOK ==
    /\ value \in Int
    /\ ready \in BOOLEAN
====
