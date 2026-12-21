---- MODULE ArrayWrites ----
EXTENDS Integers, Sequences

VARIABLE pair

Init == pair = <<1, 2>>

reverse ==
    /\ pair = <<1, 2>>
    /\ pair' = [[pair EXCEPT ![0 + 1] = pair[1 + 1]] EXCEPT ![1 + 1] = pair[0 + 1]]

reverse_defined == pair = <<1, 2>> => 1 \in 0..Len(pair) - 1 /\ 0 \in 0..Len(pair) - 1 /\ 0 \in 0..Len(pair) - 1 /\ 1 \in 0..Len([pair EXCEPT ![0 + 1] = pair[1 + 1]]) - 1

increment ==
    /\ pair = <<2, 1>>
    /\ pair' = [pair EXCEPT ![0 + 1] = pair[0 + 1] + 1]

increment_defined == pair = <<2, 1>> => 0 \in 0..Len(pair) - 1 /\ 0 \in 0..Len(pair) - 1

Next ==
    \/ reverse
    \/ increment

Spec == Init /\ [][Next]_pair

unchangedOrReversed == pair = <<1, 2>> \/ pair = <<2, 1>> \/ pair = <<3, 1>>

TypeOK == pair \in Seq(Int)
====
