---- MODULE Crossing ----

VARIABLES cars, people, seen

stopped == {"red"}

vars == <<cars, people, seen>>

Init ==
    /\ cars = "red"
    /\ people = "WAIT"
    /\ seen = {}

change(to) ==
    /\ to /= cars
    /\ people = "WAIT"
    /\ cars' = to
    /\ seen' = seen \union {cars}
    /\ UNCHANGED people

signal(to) ==
    /\ to = "WAIT" \/ cars \in stopped
    /\ people' = to
    /\ UNCHANGED <<cars, seen>>

Next ==
    \/ \E to \in {"red", "amber", "green"} : change(to)
    \/ \E to \in {"WAIT", "GO"} : signal(to)

Spec == Init /\ [][Next]_vars

peopleCrossOnlyOnRed == people = "WAIT" \/ cars = "red"

seenIsALight == \A each \in seen : each \in {"red", "amber", "green"}

TypeOK ==
    /\ cars \in {"red", "amber", "green"}
    /\ people \in {"WAIT", "GO"}
    /\ seen \in SUBSET {"red", "amber", "green"}
====
