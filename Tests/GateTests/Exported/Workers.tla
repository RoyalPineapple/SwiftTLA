---- MODULE Workers ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES done, position, ticket

people == 0..1

vars == <<done, position, ticket>>

Init ==
    /\ done = {}
    /\ position = [id2 \in people |-> "issue"]
    /\ ticket = [id3 \in people |-> None]

issue(id) ==
    /\ position[id] = "issue"
    /\ LET id4 == id IN position' = id :> "finish" @@ position /\ ticket' = id :> id4 @@ ticket /\ UNCHANGED done

issue_defined == \A id \in people : id \in DOMAIN position

finish(id) ==
    /\ position[id] = "finish"
    /\ LET ticket3 == ticket[id] IN LET ticket2 == ticket3 IN done' = done \union {ticket2} /\ position' = id :> "finished" @@ position /\ UNCHANGED ticket

finish_defined == \A id \in people : id \in DOMAIN position /\ (position[id] = "finish" => id \in DOMAIN ticket /\ ticket[id] /= None)

Terminating ==
    /\ \A id5 \in people : position[id5] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in people : issue(id)
    \/ \E id \in people : finish(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in people : SF_vars(issue(id))) /\ (\A id \in people : SF_vars(finish(id)))

TypeOK ==
    /\ done \in SUBSET Int
    /\ \A key \in DOMAIN position : key \in Int /\ position[key] \in {"issue", "finish", "finished"}
    /\ \A key2 \in DOMAIN ticket : key2 \in Int /\ ticket[key2] \in Int \union {None}
====
