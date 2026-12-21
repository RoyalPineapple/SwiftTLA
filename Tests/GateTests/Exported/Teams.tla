---- MODULE Teams ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES left, right, started, position

vars == <<left, right, started, position>>

Init ==
    /\ left = [workers |-> [done |-> {}, position |-> [id \in 0..1 |-> "issue"], ticket |-> [id2 \in 0..1 |-> None]]]
    /\ right = [workers |-> [done |-> {}, position |-> [id3 \in 0..1 |-> "issue"], ticket |-> [id4 \in 0..1 |-> None]]]
    /\ started = FALSE
    /\ position = "start"

left_workers_issue(id) ==
    /\ left.workers.position[id] = "issue"
    /\ LET id5 == id IN left' = [[left EXCEPT !.workers = [left.workers EXCEPT !.ticket = id :> id5 @@ left.workers.ticket]] EXCEPT !.workers = [[left EXCEPT !.workers = [left.workers EXCEPT !.ticket = id :> id5 @@ left.workers.ticket]].workers EXCEPT !.position = id :> "finish" @@ [left EXCEPT !.workers = [left.workers EXCEPT !.ticket = id :> id5 @@ left.workers.ticket]].workers.position]] /\ UNCHANGED <<right, started, position>>

left_workers_issue_defined == \A id \in 0..1 : id \in DOMAIN left.workers.position

left_workers_finish(id) ==
    /\ left.workers.position[id] = "finish"
    /\ LET ticket == left.workers.ticket[id] IN LET ticket2 == ticket IN left' = [[left EXCEPT !.workers = [left.workers EXCEPT !.done = left.workers.done \union {ticket2}]] EXCEPT !.workers = [[left EXCEPT !.workers = [left.workers EXCEPT !.done = left.workers.done \union {ticket2}]].workers EXCEPT !.position = id :> "finished" @@ [left EXCEPT !.workers = [left.workers EXCEPT !.done = left.workers.done \union {ticket2}]].workers.position]] /\ UNCHANGED <<right, started, position>>

left_workers_finish_defined == \A id \in 0..1 : id \in DOMAIN left.workers.position /\ (left.workers.position[id] = "finish" => id \in DOMAIN left.workers.ticket /\ left.workers.ticket[id] /= None)

right_workers_issue(id) ==
    /\ right.workers.position[id] = "issue"
    /\ LET id7 == id IN right' = [[right EXCEPT !.workers = [right.workers EXCEPT !.ticket = id :> id7 @@ right.workers.ticket]] EXCEPT !.workers = [[right EXCEPT !.workers = [right.workers EXCEPT !.ticket = id :> id7 @@ right.workers.ticket]].workers EXCEPT !.position = id :> "finish" @@ [right EXCEPT !.workers = [right.workers EXCEPT !.ticket = id :> id7 @@ right.workers.ticket]].workers.position]] /\ UNCHANGED <<left, started, position>>

right_workers_issue_defined == \A id \in 0..1 : id \in DOMAIN right.workers.position

right_workers_finish(id) ==
    /\ right.workers.position[id] = "finish"
    /\ LET ticket3 == right.workers.ticket[id] IN LET ticket4 == ticket3 IN right' = [[right EXCEPT !.workers = [right.workers EXCEPT !.done = right.workers.done \union {ticket4}]] EXCEPT !.workers = [[right EXCEPT !.workers = [right.workers EXCEPT !.done = right.workers.done \union {ticket4}]].workers EXCEPT !.position = id :> "finished" @@ [right EXCEPT !.workers = [right.workers EXCEPT !.done = right.workers.done \union {ticket4}]].workers.position]] /\ UNCHANGED <<left, started, position>>

right_workers_finish_defined == \A id \in 0..1 : id \in DOMAIN right.workers.position /\ (right.workers.position[id] = "finish" => id \in DOMAIN right.workers.ticket /\ right.workers.ticket[id] /= None)

start ==
    /\ position = "start"
    /\ started' = TRUE
    /\ position' = "finished"
    /\ UNCHANGED <<left, right>>

Terminating ==
    /\ \A id6 \in 0..1 : left.workers.position[id6] = "finished"
    /\ \A id8 \in 0..1 : right.workers.position[id8] = "finished"
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in 0..1 : left_workers_issue(id)
    \/ \E id \in 0..1 : left_workers_finish(id)
    \/ \E id \in 0..1 : right_workers_issue(id)
    \/ \E id \in 0..1 : right_workers_finish(id)
    \/ start
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in 0..1 : SF_vars(left_workers_issue(id))) /\ (\A id \in 0..1 : SF_vars(left_workers_finish(id))) /\ (\A id \in 0..1 : SF_vars(right_workers_issue(id))) /\ (\A id \in 0..1 : SF_vars(right_workers_finish(id))) /\ WF_vars(start)

TypeOK ==
    /\ left.workers.done \in SUBSET Int /\ (\A key \in DOMAIN left.workers.position : key \in Int /\ left.workers.position[key] \in {"issue", "finish", "finished"}) /\ (\A key2 \in DOMAIN left.workers.ticket : key2 \in Int /\ left.workers.ticket[key2] \in Int \union {None})
    /\ right.workers.done \in SUBSET Int /\ (\A key3 \in DOMAIN right.workers.position : key3 \in Int /\ right.workers.position[key3] \in {"issue", "finish", "finished"}) /\ (\A key4 \in DOMAIN right.workers.ticket : key4 \in Int /\ right.workers.ticket[key4] \in Int \union {None})
    /\ started \in BOOLEAN
    /\ position \in {"start", "finished"}
====
