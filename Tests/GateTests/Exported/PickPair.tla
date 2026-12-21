---- MODULE PickPair ----
EXTENDS Integers, Sequences

VARIABLE pair

Init == pair = <<>>

take ==
    /\ Len(pair) = 0
    /\ \E first \in 0..2 : \E second \in 0..first - 1 : pair' = <<first, second>>

take_defined == Len(pair) = 0 => (\A first \in 0..2 : 0 <= first)

Next == take

Spec == Init /\ [][Next]_pair

TypeOK == pair \in Seq(Int)
====
