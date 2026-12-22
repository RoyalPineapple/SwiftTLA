---- MODULE Stuck ----

VARIABLES ready, position

vars == <<ready, position>>

Init ==
    /\ ready = FALSE
    /\ position = "go"

go ==
    /\ position = "go"
    /\ ready
    /\ ready' = FALSE
    /\ position' = "Done"

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ go
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(go)

TypeOK ==
    /\ ready \in BOOLEAN
    /\ position \in {"go", "Done"}
====
