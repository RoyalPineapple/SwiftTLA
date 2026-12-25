---- MODULE ShiftWorker ----
EXTENDS Integers, Sequences

VARIABLES jobs, position, requestedEffects

vars == <<jobs, position, requestedEffects>>

Init ==
    /\ jobs = 0
    /\ position = "start"
    /\ requestedEffects = <<>>

assign ==
    /\ jobs' = jobs + 1
    /\ requestedEffects' = <<>>
    /\ UNCHANGED position

start ==
    /\ position = "start"
    /\ jobs > 0
    /\ jobs' = jobs - 1
    /\ position' = "finish"
    /\ requestedEffects' = <<>>

finish ==
    /\ position = "finish"
    /\ position' = "Done"
    /\ requestedEffects' = Append(<<>>, [finished |-> <<>>])
    /\ UNCHANGED jobs

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ assign
    \/ start
    \/ finish
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((start \/ finish) /\ (~UNCHANGED <<jobs, position>> \/ requestedEffects' /= <<>>)) /\ WF_vars(Next /\ (~UNCHANGED <<jobs, position>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ jobs \in Int
    /\ position \in {"start", "finish", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"finished"} THEN requestedEffects[position2].finished = <<>> ELSE FALSE)
====
