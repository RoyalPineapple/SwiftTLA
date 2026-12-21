---- MODULE BallotUnguarded ----
EXTENDS TLC

CONSTANTS ann, bo, cy

VARIABLE seen

Init == seen = ann :> TRUE

look(voter) ==
    /\ seen[voter]
    /\ seen' = voter :> FALSE @@ seen

look_defined == \A voter \in {ann, bo, cy} : voter \in DOMAIN seen

Next == \E voter \in {ann, bo, cy} : look(voter)

Spec == Init /\ [][Next]_seen

TypeOK == \A key \in DOMAIN seen : key \in {ann, bo, cy} /\ seen[key] \in BOOLEAN
====
