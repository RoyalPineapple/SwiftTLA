---- MODULE ArrayWritePastEnd ----
EXTENDS Integers, Sequences

VARIABLE row

Init == row = <<0>>

write == row' = [row EXCEPT ![1 + 1] = 9]

write_defined == 1 \in 0..Len(row) - 1

Next == write

Spec == Init /\ [][Next]_row

TypeOK == row \in Seq(Int)
====
