---- MODULE Signal ----

VARIABLES ready, done, position

vars == <<ready, done, position>>

Init ==
    /\ ready = FALSE
    /\ done = FALSE
    /\ position = "work"

wake ==
    /\ ~ready
    /\ ready' = TRUE
    /\ UNCHANGED <<done, position>>

work ==
    /\ position = "work"
    /\ ready
    /\ done' = TRUE
    /\ position' = "finished"
    /\ UNCHANGED ready

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ wake
    \/ work
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(work)

TypeOK ==
    /\ ready \in BOOLEAN
    /\ done \in BOOLEAN
    /\ position \in {"work", "finished"}
====
