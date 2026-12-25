---- MODULE ZZKeep ----
EXTENDS Integers

CONSTANT None

VARIABLES asks, yes, position, a

vars == <<asks, yes, position, a>>

Init ==
    /\ asks = 0
    /\ yes = 0
    /\ position = "ready"
    /\ a = None

go ==
    /\ asks < 2
    /\ asks' = asks + 1
    /\ UNCHANGED <<yes, position, a>>

ready ==
    /\ position = "ready"
    /\ asks > yes
    /\ position' = "oracle_ask"
    /\ UNCHANGED <<asks, yes, a>>

oracle_ask ==
    /\ position = "oracle_ask"
    /\ \E answer \in {FALSE, TRUE} : position' = "wait" /\ a' = answer /\ UNCHANGED <<asks, yes>>

wait ==
    /\ position = "wait"
    /\ LET a5 == a IN LET a2 == a5 IN position' = "record" /\ UNCHANGED <<asks, yes, a>>

wait_defined == position = "wait" => a /= None

record ==
    /\ position = "record"
    /\ LET a3 == a IN LET a4 == a3 IN IF ~a4 THEN asks' = asks - 0 /\ yes' = yes + 1 /\ position' = "ready" /\ UNCHANGED a ELSE yes' = yes + 1 /\ position' = "ready" /\ UNCHANGED <<asks, a>>

record_defined == position = "record" => a /= None

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ go
    \/ ready
    \/ oracle_ask
    \/ wait
    \/ record
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(ready \/ oracle_ask \/ wait \/ record)

TypeOK ==
    /\ asks \in Int
    /\ yes \in Int
    /\ position \in {"ready", "oracle_ask", "wait", "record", "Done"}
    /\ a \in BOOLEAN \union {None}
====
