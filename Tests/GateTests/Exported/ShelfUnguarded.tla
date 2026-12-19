---- MODULE ShelfUnguarded ----
EXTENDS Integers, Sequences

VARIABLE row

Init == row = <<1>>

take(position) == row' = SubSeq(row, 1, position) \o SubSeq(row, position + 2, Len(row))

take_defined == \A position \in 0..1 : position \in 0..Len(row) - 1

Next == \E position \in 0..1 : take(position)

Spec == Init /\ [][Next]_row

TypeOK == row \in Seq(Int)
====
