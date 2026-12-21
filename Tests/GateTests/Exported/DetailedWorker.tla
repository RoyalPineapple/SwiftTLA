---- MODULE DetailedWorker ----
EXTENDS Integers

VARIABLES first, second, position

vars == <<first, second, position>>

Init ==
    /\ first = 0
    /\ second = 0
    /\ position = "begin"

begin ==
    /\ position = "begin"
    /\ first' = 1
    /\ position' = "finish"
    /\ UNCHANGED second

finish ==
    /\ position = "finish"
    /\ second' = 1
    /\ position' = "finished"
    /\ UNCHANGED first

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ begin
    \/ finish
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(begin) /\ WF_vars(finish)

simple_target == INSTANCE SimpleWorker WITH value <- first + second, position <- position

simple == simple_target!Spec

TypeOK ==
    /\ first \in Int
    /\ second \in Int
    /\ position \in {"begin", "finish", "finished"}
====
