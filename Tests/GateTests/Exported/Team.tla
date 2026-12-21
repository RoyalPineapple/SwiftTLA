---- MODULE Team ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLE workers

Init == workers = [done |-> {}, position |-> [id \in 0..1 |-> "issue"], ticket |-> [id2 \in 0..1 |-> None]]

workers_issue(id) ==
    /\ workers.position[id] = "issue"
    /\ LET id3 == id IN workers' = [[workers EXCEPT !.ticket = id :> id3 @@ workers.ticket] EXCEPT !.position = id :> "finish" @@ [workers EXCEPT !.ticket = id :> id3 @@ workers.ticket].position]

workers_issue_defined == \A id \in 0..1 : id \in DOMAIN workers.position

workers_finish(id) ==
    /\ workers.position[id] = "finish"
    /\ LET ticket == workers.ticket[id] IN LET ticket2 == ticket IN workers' = [[workers EXCEPT !.done = workers.done \union {ticket2}] EXCEPT !.position = id :> "finished" @@ [workers EXCEPT !.done = workers.done \union {ticket2}].position]

workers_finish_defined == \A id \in 0..1 : id \in DOMAIN workers.position /\ (workers.position[id] = "finish" => id \in DOMAIN workers.ticket /\ workers.ticket[id] /= None)

Terminating ==
    /\ \A id4 \in 0..1 : workers.position[id4] = "finished"
    /\ UNCHANGED workers

Next ==
    \/ \E id \in 0..1 : workers_issue(id)
    \/ \E id \in 0..1 : workers_finish(id)
    \/ Terminating

Spec == Init /\ [][Next]_workers /\ (\A id \in 0..1 : SF_workers(workers_issue(id))) /\ (\A id \in 0..1 : SF_workers(workers_finish(id)))

TypeOK == workers.done \in SUBSET Int /\ (\A key \in DOMAIN workers.position : key \in Int /\ workers.position[key] \in {"issue", "finish", "finished"}) /\ (\A key2 \in DOMAIN workers.ticket : key2 \in Int /\ workers.ticket[key2] \in Int \union {None})
====
