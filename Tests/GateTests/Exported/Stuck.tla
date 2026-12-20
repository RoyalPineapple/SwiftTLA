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
    /\ position' = "finished"

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ go
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(go)

TypeOK ==
    /\ ready \in BOOLEAN
    /\ position \in {"go", "finished"}
====
