---- MODULE Rounds ----
EXTENDS Integers, Sequences

VARIABLES values, position, unused, round, index

rounds == 2

vars == <<values, position, unused, round, index>>

Init ==
    /\ values = <<>>
    /\ position = "append"
    /\ unused = 3
    /\ round = 1
    /\ index = 0

append ==
    /\ position = "append"
    /\ LET round3 == round IN LET index5 == index IN LET round2 == round3 IN LET index2 == index5 IN values' = Append(values, round2 * 10 + index2) /\ position' = "stop" /\ UNCHANGED <<unused, round, index>>

stop ==
    /\ position = "stop"
    /\ LET index3 == index IN LET index4 == index3 IN IF index4 = 1 THEN IF round < 2 THEN position' = "append" /\ round' = round + 1 /\ index' = 0 /\ UNCHANGED <<values, unused>> ELSE position' = "finished" /\ UNCHANGED <<values, unused, round, index>> ELSE IF index < 2 THEN position' = "append" /\ index' = index + 1 /\ UNCHANGED <<values, unused, round>> ELSE IF round < 2 THEN position' = "append" /\ round' = round + 1 /\ index' = 0 /\ UNCHANGED <<values, unused>> ELSE position' = "finished" /\ UNCHANGED <<values, unused, round, index>>

unreachable ==
    /\ position = "unreachable"
    /\ LET unused3 == unused IN LET unused2 == unused3 IN IF unused < 3 THEN values' = Append(values, unused2) /\ position' = "unreachable" /\ unused' = unused + 1 /\ UNCHANGED <<round, index>> ELSE values' = Append(values, unused2) /\ position' = "finished" /\ UNCHANGED <<unused, round, index>>

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ append
    \/ stop
    \/ unreachable
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(append) /\ WF_vars(stop) /\ WF_vars(unreachable)

ordered == <>(values = <<10, 11, 20, 21>>)

TypeOK ==
    /\ values \in Seq(Int)
    /\ position \in {"append", "stop", "unreachable", "finished"}
    /\ unused \in Int
    /\ round \in Int
    /\ index \in Int
====
