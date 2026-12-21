---- MODULE ArrayWrites ----
EXTENDS Integers, Sequences

VARIABLE pair

Init == pair = <<1, 2>>

reverse ==
    /\ pair = <<1, 2>>
    /\ pair' = (LET leftIndex == 0 IN LET rightIndex == 1 IN [[pair EXCEPT ![rightIndex + 1] = pair[leftIndex + 1]] EXCEPT ![leftIndex + 1] = pair[rightIndex + 1]])

reverse_defined == pair = <<1, 2>> => (LET leftIndex == 0 IN LET rightIndex == 1 IN leftIndex \in 0..Len(pair) - 1 /\ rightIndex \in 0..Len(pair) - 1 /\ rightIndex \in 0..Len(pair) - 1 /\ leftIndex \in 0..Len([pair EXCEPT ![rightIndex + 1] = pair[leftIndex + 1]]) - 1)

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
