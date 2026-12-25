---- MODULE ServiceLock ----
EXTENDS Integers

VARIABLES locked, position

vars == <<locked, position>>

Init ==
    /\ locked = TRUE
    /\ position = "opened"

unlock ==
    /\ locked
    /\ locked' = FALSE
    /\ UNCHANGED position

opened ==
    /\ position = "opened"
    /\ ~locked
    /\ position' = "timer_wait"
    /\ UNCHANGED locked

timer_wait ==
    /\ position = "timer_wait"
    /\ LET seconds == 5 IN position' = "close" /\ UNCHANGED locked

close ==
    /\ position = "close"
    /\ locked' = TRUE
    /\ position' = "opened"

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ unlock
    \/ opened
    \/ timer_wait
    \/ close
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(opened \/ timer_wait \/ close)

locksAgain == []<>locked

TypeOK ==
    /\ locked \in BOOLEAN
    /\ position \in {"opened", "timer_wait", "close", "Done"}
====
