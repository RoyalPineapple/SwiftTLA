---- MODULE Board ----
EXTENDS Integers, TLC

CONSTANT Job2IDs

VARIABLE jobs

Init == jobs = <<>>

add(id) ==
    /\ id \notin DOMAIN jobs
    /\ LET copyKey == id IN jobs' = copyKey :> [step |-> 0] @@ jobs

Next == \E id \in Job2IDs : add(id)

Spec == Init /\ [][Next]_jobs

TypeOK == \A key \in DOMAIN jobs : key \in Job2IDs /\ jobs[key] \in [step: Int]
====
