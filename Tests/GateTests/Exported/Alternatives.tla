---- MODULE Alternatives ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES totals, position, amount

people == 0..1

vars == <<totals, position, amount>>

Init ==
    /\ totals = <<>>
    /\ position = [id2 \in people |-> "first"]
    /\ amount = [id3 \in people |-> None]

first(id) ==
    /\ position[id] = "first"
    /\ LET id4 == id IN IF id4 = 0 THEN position' = id :> "small" @@ position /\ UNCHANGED <<totals, amount>> ELSE position' = id :> "large" @@ position /\ UNCHANGED <<totals, amount>>

first_defined == \A id \in people : id \in DOMAIN position

small(id) ==
    /\ position[id] = "small"
    /\ position' = id :> "record" @@ position
    /\ amount' = id :> 2 @@ amount
    /\ UNCHANGED totals

small_defined == \A id \in people : id \in DOMAIN position

large(id) ==
    /\ position[id] = "large"
    /\ position' = id :> "record" @@ position
    /\ amount' = id :> 5 @@ amount
    /\ UNCHANGED totals

large_defined == \A id \in people : id \in DOMAIN position

record(id) ==
    /\ position[id] = "record"
    /\ LET amount3 == amount[id] IN LET id5 == id IN LET amount2 == amount3 IN totals' = id5 :> amount2 @@ totals /\ position' = id :> "finished" @@ position /\ UNCHANGED amount

record_defined == \A id \in people : id \in DOMAIN position /\ (position[id] = "record" => id \in DOMAIN amount /\ amount[id] /= None)

Terminating ==
    /\ \A id6 \in people : position[id6] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in people : first(id)
    \/ \E id \in people : small(id)
    \/ \E id \in people : large(id)
    \/ \E id \in people : record(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in people : WF_vars(first(id))) /\ (\A id \in people : WF_vars(small(id))) /\ (\A id \in people : WF_vars(large(id))) /\ (\A id \in people : WF_vars(record(id)))

eachPath == <>(totals = 0 :> 2 @@ 1 :> 5)

TypeOK ==
    /\ \A key \in DOMAIN totals : key \in Int /\ totals[key] \in Int
    /\ \A key2 \in DOMAIN position : key2 \in Int /\ position[key2] \in {"first", "small", "large", "record", "finished"}
    /\ \A key3 \in DOMAIN amount : key3 \in Int /\ amount[key3] \in Int \union {None}
====
