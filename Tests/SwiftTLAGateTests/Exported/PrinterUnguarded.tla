---- MODULE PrinterUnguarded ----
EXTENDS Integers, Sequences

VARIABLE queue

Init == queue = <<1>>

print == queue' = Tail(queue)

print_defined == queue /= <<>>

Next == print

Spec == Init /\ [][Next]_queue

TypeOK == queue \in Seq(Int)
====
