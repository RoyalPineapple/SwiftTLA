---- MODULE Dispatcher ----
EXTENDS Integers, Sequences

VARIABLES worker, worker_inbox, position

vars == <<worker, worker_inbox, position>>

Init ==
    /\ worker = [ready |-> FALSE, done |-> FALSE, position |-> "work"]
    /\ worker_inbox = <<>>
    /\ position = "start"

worker_receive ==
    /\ Len(worker_inbox) > 0
    /\ LET message == worker_inbox[0 + 1] IN ~worker.ready /\ worker' = [worker EXCEPT !.ready = TRUE] /\ worker_inbox' = Tail(worker_inbox) /\ UNCHANGED position

worker_receive_defined == Len(worker_inbox) > 0 => 0 \in 0..Len(worker_inbox) - 1 /\ (LET message == worker_inbox[0 + 1] IN worker_inbox /= <<>>)

worker_work ==
    /\ worker.position = "work"
    /\ worker.ready
    /\ \E __write \in {[worker EXCEPT !.done = TRUE]} : worker' = [__write EXCEPT !.position = "Done"] /\ UNCHANGED <<worker_inbox, position>>

start ==
    /\ Len(worker_inbox) = 0 \/ Len(worker_inbox) + 1 <= 1
    /\ position = "start"
    /\ worker_inbox' = Append(worker_inbox, [wake |-> <<>>])
    /\ position' = "Done"
    /\ UNCHANGED worker

Terminating ==
    /\ worker.position = "Done"
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ worker_receive
    \/ worker_work
    \/ start
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(worker_receive) /\ WF_vars(worker_work) /\ WF_vars(start)

NoQueueOverfill == Len(worker_inbox) <= 1

worker_inbox_takes ==
    /\ Len(worker_inbox) > 0
    /\ LET message == worker_inbox[0 + 1] IN ~worker.ready /\ worker' = [worker EXCEPT !.ready = TRUE] /\ worker_inbox' = Tail(worker_inbox) /\ UNCHANGED position

NoUnacceptedMessage == worker_inbox = <<>> \/ ENABLED worker_inbox_takes

NoStuckMailbox == worker_inbox /= <<>> => ENABLED (worker_receive \/ worker_work \/ start)

TypeOK ==
    /\ worker \in [ready: BOOLEAN, done: BOOLEAN, position: {"work", "Done"}]
    /\ DOMAIN worker_inbox = 1..Len(worker_inbox) /\ (\A position2 \in DOMAIN worker_inbox : IF DOMAIN worker_inbox[position2] = {"wake"} THEN worker_inbox[position2].wake = <<>> ELSE FALSE)
    /\ position \in {"start", "Done"}
====
