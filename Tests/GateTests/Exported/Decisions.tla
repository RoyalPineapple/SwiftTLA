---- MODULE Decisions ----
EXTENDS Integers, Sequences

CONSTANT None

VARIABLES marks, index, position, selected

SwiftRepeated(x, n) == [i \in 1..n |-> x]

vars == <<marks, index, position, selected>>

ASSUME 2 >= 0

Init ==
    /\ marks = SwiftRepeated(0, 2)
    /\ index = 0
    /\ position = "sample"
    /\ selected = None

sample ==
    /\ position = "sample"
    /\ IF index < Len(marks) THEN IF ~(index = 1) = None THEN IF index = 1 THEN position' = "select" /\ selected' = (index = 1) /\ UNCHANGED <<marks, index>> ELSE position' = "skip" /\ selected' = (index = 1) /\ UNCHANGED <<marks, index>> ELSE position' = "finished" /\ selected' = (index = 1) /\ UNCHANGED <<marks, index>> ELSE position' = "finished" /\ selected' = None /\ UNCHANGED <<marks, index>>

sample_defined == position = "sample" => (index < Len(marks) => (~(index = 1) = None => (index = 1) /= None))

select ==
    /\ position = "select"
    /\ marks' = [marks EXCEPT ![index + 1] = 2]
    /\ index' = index + 1
    /\ position' = "sample"
    /\ UNCHANGED selected

select_defined == position = "select" => index \in 0..Len(marks) - 1

skip ==
    /\ position = "skip"
    /\ marks' = [marks EXCEPT ![index + 1] = 1]
    /\ index' = index + 1
    /\ position' = "sample"
    /\ UNCHANGED selected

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
    /\ selected \in BOOLEAN \union {None}
====
