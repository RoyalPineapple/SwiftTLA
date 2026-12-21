---- MODULE Decisions ----
EXTENDS Integers, Sequences

VARIABLES marks, index, position

SwiftRepeated(x, n) == [i \in 1..n |-> x]

vars == <<marks, index, position>>

ASSUME 2 >= 0

Init ==
    /\ marks = SwiftRepeated(0, 2)
    /\ index = 0
    /\ position = "sample"

sample ==
    /\ position = "sample"
    /\ IF index < Len(marks) THEN IF index = 1 THEN position' = "select" /\ UNCHANGED <<marks, index>> ELSE position' = "skip" /\ UNCHANGED <<marks, index>> ELSE position' = "finished" /\ UNCHANGED <<marks, index>>

select ==
    /\ position = "select"
    /\ marks' = [marks EXCEPT ![index + 1] = 2]
    /\ index' = index + 1
    /\ position' = "sample"

select_defined == position = "select" => index \in 0..Len(marks) - 1

skip ==
    /\ position = "skip"
    /\ marks' = [marks EXCEPT ![index + 1] = 1]
    /\ index' = index + 1
    /\ position' = "sample"

skip_defined == position = "skip" => index \in 0..Len(marks) - 1

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ sample
    \/ select
    \/ skip
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(sample) /\ WF_vars(select) /\ WF_vars(skip)

ordered == <>(marks = <<1, 2>>)

TypeOK ==
    /\ marks \in Seq(Int)
    /\ index \in Int
    /\ position \in {"sample", "select", "skip", "finished"}
====
