---- MODULE MissingWrite ----
EXTENDS Integers, TLC

VARIABLE scores

Init == scores = 1 :> 10 @@ 2 :> 20

write == scores' = [scores EXCEPT ![3] = 30]

write_defined == 3 \in DOMAIN scores

Next == write

Spec == Init /\ [][Next]_scores

TypeOK == \A key \in DOMAIN scores : key \in Int /\ scores[key] \in Int
====
