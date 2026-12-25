---- MODULE ZZPinger ----

VARIABLES on, position

vars == <<on, position>>

Init ==
    /\ on = FALSE
    /\ position = "started"

start ==
    /\ ~on
    /\ on' = TRUE
    /\ UNCHANGED position

started ==
    /\ position = "started"
    /\ on
    /\ position' = "pinger_ping"
    /\ UNCHANGED on

pinger_ping ==
    /\ position = "pinger_ping"
    /\ position' = "pinger_ping"
    /\ UNCHANGED on

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ start
    \/ started
    \/ pinger_ping
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(started \/ pinger_ping)

TypeOK ==
    /\ on \in BOOLEAN
    /\ position \in {"started", "pinger_ping", "Done"}
====
