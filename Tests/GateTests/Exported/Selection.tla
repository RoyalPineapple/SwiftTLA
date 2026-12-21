---- MODULE Selection ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES seen, position, first, second

people == 0..2

vars == <<seen, position, first, second>>

Init ==
    /\ seen = <<>>
    /\ position = [id2 \in people |-> "begin"]
    /\ first = [id3 \in people |-> None]
    /\ second = [id4 \in people |-> None]

begin(id) ==
    /\ position[id] = "begin"
    /\ LET id5 == id IN seen' = id5 :> 0 @@ seen /\ position' = id :> "read" @@ position /\ UNCHANGED <<first, second>>

begin_defined == \A id \in people : id \in DOMAIN position

read(id) ==
    /\ position[id] = "read"
    /\ LET id6 == id IN IF id6 > 0 THEN IF ~id6 = None THEN position' = id :> "confirm" @@ position /\ first' = id :> id6 @@ first /\ UNCHANGED <<seen, second>> ELSE position' = id :> "skip" @@ position /\ first' = id :> id6 @@ first /\ UNCHANGED <<seen, second>> ELSE position' = id :> "skip" @@ position /\ first' = id :> None @@ first /\ UNCHANGED <<seen, second>>

read_defined == \A id \in people : id \in DOMAIN position

confirm(id) ==
    /\ position[id] = "confirm"
    /\ LET first2 == first[id] IN LET value == first2 IN IF value = 2 THEN IF ~value + 1 = None THEN position' = id :> "record" @@ position /\ second' = id :> value + 1 @@ second /\ UNCHANGED <<seen, first>> ELSE position' = id :> "finished" @@ position /\ second' = id :> value + 1 @@ second /\ UNCHANGED <<seen, first>> ELSE position' = id :> "finished" @@ position /\ second' = id :> None @@ second /\ UNCHANGED <<seen, first>>

confirm_defined == \A id \in people : id \in DOMAIN position /\ (position[id] = "confirm" => id \in DOMAIN first /\ first[id] /= None)

record(id) ==
    /\ position[id] = "record"
    /\ LET second2 == second[id] IN LET id7 == id IN LET value2 == second2 IN seen' = id7 :> value2 @@ seen /\ position' = id :> "finished" @@ position /\ UNCHANGED <<first, second>>

record_defined == \A id \in people : id \in DOMAIN position /\ (position[id] = "record" => id \in DOMAIN second /\ second[id] /= None)

skip(id) ==
    /\ position[id] = "skip"
    /\ LET id8 == id IN seen' = id8 :> -1 @@ seen /\ position' = id :> "finished" @@ position /\ UNCHANGED <<first, second>>

skip_defined == \A id \in people : id \in DOMAIN position

Terminating ==
    /\ \A id9 \in people : position[id9] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in people : begin(id)
    \/ \E id \in people : read(id)
    \/ \E id \in people : confirm(id)
    \/ \E id \in people : record(id)
    \/ \E id \in people : skip(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in people : WF_vars(begin(id))) /\ (\A id \in people : WF_vars(read(id))) /\ (\A id \in people : WF_vars(confirm(id))) /\ (\A id \in people : WF_vars(record(id))) /\ (\A id \in people : WF_vars(skip(id)))

eachPath == <>(seen = 0 :> -1 @@ 1 :> 0 @@ 2 :> 3)

TypeOK ==
    /\ \A key \in DOMAIN seen : key \in Int /\ seen[key] \in Int
    /\ \A key2 \in DOMAIN position : key2 \in Int /\ position[key2] \in {"begin", "read", "confirm", "record", "skip", "finished"}
    /\ \A key3 \in DOMAIN first : key3 \in Int /\ first[key3] \in Int \union {None}
    /\ \A key4 \in DOMAIN second : key4 \in Int /\ second[key4] \in Int \union {None}
====
