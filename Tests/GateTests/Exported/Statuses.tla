---- MODULE Statuses ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES current, number, entries, numbers

vars == <<current, number, entries, numbers>>

Init ==
    /\ current = "none"
    /\ number = None
    /\ entries = 1 :> "ready"
    /\ numbers = 1 :> 4

read(key) ==
    /\ current' = (IF key \in DOMAIN entries THEN entries[key] ELSE "none")
    /\ number' = (IF key \in DOMAIN numbers THEN numbers[key] ELSE None)
    /\ UNCHANGED <<entries, numbers>>

Next == \E key \in 0..1 : read(key)

Spec == Init /\ [][Next]_vars

together == (current = "none") = (number = None)

found_defined == current = "none" \/ (current /= "none" /\ (current = "ready" => number /= None))

found == IF current = "none" THEN TRUE ELSE current = "ready" /\ number = 4

TypeOK ==
    /\ current \in {"ready"} \union {"none"}
    /\ number \in Int \union {None}
    /\ \A key2 \in DOMAIN entries : key2 \in Int /\ entries[key2] \in {"ready"}
    /\ \A key3 \in DOMAIN numbers : key3 \in Int /\ numbers[key3] \in Int
====
