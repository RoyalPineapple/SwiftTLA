---- MODULE Team ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLE workers

Init == workers = [done |-> {}, position |-> [id \in 0..1 |-> "issue"], ticket |-> [id2 \in 0..1 |-> None]]

workers_issue(id) ==
    /\ workers.position[id] = "issue"
    /\ LET id3 == id IN \E __write \in {[workers EXCEPT !.ticket = id :> id3 @@ workers.ticket]} : workers' = [__write EXCEPT !.position = id :> "finish" @@ __write.position]

workers_issue_defined == \A id \in 0..1 : id \in DOMAIN workers.position

workers_finish(id) ==
    /\ workers.position[id] = "finish"
    /\ LET ticket == workers.ticket[id] IN LET ticket2 == ticket IN \E __write2 \in {[workers EXCEPT !.done = workers.done \union {ticket2}]} : workers' = [__write2 EXCEPT !.position = id :> "Done" @@ __write2.position]

workers_finish_defined == \A id \in 0..1 : id \in DOMAIN workers.position /\ (workers.position[id] = "finish" => id \in DOMAIN workers.ticket /\ workers.ticket[id] /= None)

Terminating ==
    /\ \A id4 \in 0..1 : workers.position[id4] = "Done"
    /\ UNCHANGED workers

Next ==
    \/ \E id \in 0..1 : workers_issue(id)
    \/ \E id \in 0..1 : workers_finish(id)
    \/ Terminating

Spec == Init /\ [][Next]_workers /\ (\A id \in 0..1 : SF_workers(workers_issue(id) \/ workers_finish(id)))

TypeOK == workers.done \in SUBSET Int /\ (\A key3 \in DOMAIN workers.position : key3 \in Int /\ workers.position[key3] \in {"issue", "finish", "Done"}) /\ (\A key4 \in DOMAIN workers.ticket : key4 \in Int /\ workers.ticket[key4] \in Int \union {None})
====
