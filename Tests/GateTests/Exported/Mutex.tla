---- MODULE Mutex ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES holder, position

workers == 0..1

vars == <<holder, position>>

Init ==
    /\ holder = None
    /\ position = [id2 \in workers |-> "rest"]

rest(id) ==
    /\ position[id] = "rest"
    /\ LET id3 == id IN position' = id :> "acquire" @@ position /\ UNCHANGED holder

rest_defined == \A id \in workers : id \in DOMAIN position

acquire(id) ==
    /\ position[id] = "acquire"
    /\ LET id4 == id IN IF holder = None THEN holder' = id4 /\ position' = id :> "release" @@ position ELSE UNCHANGED <<holder, position>>

acquire_defined == \A id \in workers : id \in DOMAIN position

release(id) ==
    /\ position[id] = "release"
    /\ LET id5 == id IN holder' = None /\ position' = id :> "rest" @@ position

release_defined == \A id \in workers : id \in DOMAIN position

Terminating ==
    /\ \A id6 \in workers : position[id6] = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in workers : rest(id)
    \/ \E id \in workers : acquire(id)
    \/ \E id \in workers : release(id)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in workers : WF_vars(acquire(id))) /\ (\A id \in workers : WF_vars(release(id)))

theLockComesBack == \A id \in workers : holder = id ~> holder /= id

TypeOK ==
    /\ holder \in Int \union {None}
    /\ \A key \in DOMAIN position : key \in Int /\ position[key] \in {"rest", "acquire", "release", "finished"}
====
