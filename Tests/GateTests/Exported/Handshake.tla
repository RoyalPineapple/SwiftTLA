---- MODULE Handshake ----
EXTENDS FiniteSets, Integers, TLC

VARIABLES greeted, done, position

sides == 0..1

vars == <<greeted, done, position>>

Init ==
    /\ greeted = {}
    /\ done = {}
    /\ position = [id2 \in sides |-> "wave"]

wave(id) ==
    /\ position[id] = "wave"
    /\ LET me == id IN greeted' = greeted \union {me} /\ position' = id :> "waitForOther" @@ position /\ UNCHANGED done

wave_defined == \A id \in sides : id \in DOMAIN position

waitForOther(id) ==
    /\ position[id] = "waitForOther"
    /\ LET me2 == id IN IF Cardinality(greeted) = 2 THEN position' = id :> "finish" @@ position /\ UNCHANGED <<greeted, done>> ELSE UNCHANGED <<greeted, done, position>>

waitForOther_defined == \A id \in sides : id \in DOMAIN position

finish(id) ==
    /\ position[id] = "finish"
    /\ LET id3 == id IN done' = done \union {id3} /\ position' = id :> "finished" @@ position /\ UNCHANGED greeted

finish_defined == \A id \in sides : id \in DOMAIN position

Terminating ==
    /\ \A id4 \in sides : position[id4] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in sides : wave(id)
    \/ \E id \in sides : waitForOther(id)
    \/ \E id \in sides : finish(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in sides : WF_vars(wave(id))) /\ (\A id \in sides : WF_vars(waitForOther(id))) /\ (\A id \in sides : WF_vars(finish(id)))

doneOnlyAfterBothGreet == done = {} \/ Cardinality(greeted) = 2

bothFinish == <>(Cardinality(done) = 2)

TypeOK ==
    /\ greeted \in SUBSET Int
    /\ done \in SUBSET Int
    /\ \A key \in DOMAIN position : key \in Int /\ position[key] \in {"wave", "waitForOther", "finish", "finished"}
====
