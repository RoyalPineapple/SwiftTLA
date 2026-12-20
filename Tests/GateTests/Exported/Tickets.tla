---- MODULE Tickets ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES issued, used, position, ticket

people == 0..1

vars == <<issued, used, position, ticket>>

Init ==
    /\ issued = 0
    /\ used = <<>>
    /\ position = [id2 \in people |-> "take"]
    /\ ticket = [id3 \in people |-> None]

take(id) ==
    /\ position[id] = "take"
    /\ LET id4 == id IN issued' = issued + 1 /\ position' = id :> "use" @@ position /\ ticket' = id :> issued + 1 @@ ticket /\ UNCHANGED used

take_defined == \A id \in people : id \in DOMAIN position

use(id) ==
    /\ position[id] = "use"
    /\ LET ticket3 == ticket[id] IN LET id5 == id IN LET ticket2 == ticket3 IN used' = id5 :> ticket2 @@ used /\ position' = id :> "finished" @@ position /\ UNCHANGED <<issued, ticket>>

use_defined == \A id \in people : id \in DOMAIN position /\ (position[id] = "use" => id \in DOMAIN ticket /\ ticket[id] /= None)

Terminating ==
    /\ \A id6 \in people : position[id6] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in people : take(id)
    \/ \E id \in people : use(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in people : WF_vars(take(id))) /\ (\A id \in people : WF_vars(use(id)))

ticketsAreIssued == \A each \in {used[i] : i \in DOMAIN used} : each >= 1 /\ each <= issued

TypeOK ==
    /\ issued \in Int
    /\ \A key \in DOMAIN used : key \in Int /\ used[key] \in Int
    /\ \A key2 \in DOMAIN position : key2 \in Int /\ position[key2] \in {"take", "use", "finished"}
    /\ \A key3 \in DOMAIN ticket : key3 \in Int /\ ticket[key3] \in Int \union {None}
====
