---- MODULE Lift ----
EXTENDS Integers

VARIABLES floor, calls, served

SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y

floors == 0..2

vars == <<floor, calls, served>>

Init ==
    /\ floor = 0
    /\ calls = {}
    /\ served = 0

call(from) ==
    /\ from /= floor
    /\ calls' = calls \union {from}
    /\ UNCHANGED <<floor, served>>

move ==
    /\ ~calls = {}
    /\ LET next == SwiftMin({target \in calls : \A each3 \in calls : target <= each3}) IN floor' = next /\ calls' = calls \ {next} /\ served' = served + 1

move_defined == ~calls = {} => {target \in calls : \A each3 \in calls : target <= each3} /= {}

Next ==
    \/ \E from \in floors : call(from)
    \/ move

Spec == Init /\ [][Next]_vars /\ WF_vars(move)

neverCalledToItsOwnFloor == ~floor \in calls

fewServed == served < 3

theLowestCallIsServed == \A at \in floors : at \in calls /\ (\A each \in calls : at <= each) ~> floor = at \/ (\E each2 \in calls : each2 < at)

TypeOK ==
    /\ floor \in Int
    /\ calls \in SUBSET Int
    /\ served \in Int
====
