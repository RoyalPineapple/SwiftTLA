---- MODULE SimpleWorker ----
EXTENDS Integers

VARIABLES value, position

vars == <<value, position>>

Init ==
    /\ value = 0
    /\ position = "begin"

begin ==
    /\ position = "begin"
    /\ value' = 1
    /\ position' = "finish"

finish ==
    /\ position = "finish"
    /\ value' = 2
    /\ position' = "finished"

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ begin
    \/ finish
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(begin) /\ WF_vars(finish)

TypeOK ==
    /\ value \in Int
    /\ position \in {"begin", "finish", "finished"}
====
