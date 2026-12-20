---- MODULE RangeOrder ----
EXTENDS Integers, Sequences

VARIABLE window

RECURSIVE SwiftFlatten(_)

SwiftFlatten(s) == IF s = <<>> THEN <<>> ELSE Head(s) \o SwiftFlatten(Tail(s))

repeated == SwiftFlatten([index \in 1..window.upperBound - window.lowerBound |-> LET key == window.lowerBound + index - 1 IN <<key, key>>])

grid == UNION {{row * 10 + column : column \in 1..2} : row \in window.lowerBound..window.upperBound - 1}

Init == window = [lowerBound |-> 1, upperBound |-> 1]

advance ==
    /\ window.lowerBound..window.upperBound - 1 = {}
    /\ IF window = [lowerBound |-> 1, upperBound |-> 1] THEN window' = [lowerBound |-> 2, upperBound |-> 2] ELSE window' = [lowerBound |-> 2, upperBound |-> 5]

Next == advance

Spec == Init /\ [][Next]_window

inOrder == IF window.lowerBound..window.upperBound - 1 = {} THEN Len(repeated) = 0 /\ grid = {} ELSE repeated = <<2, 2, 3, 3, 4, 4>> /\ grid = {21, 22, 31, 32, 41, 42}

TypeOK == window \in [lowerBound: Int, upperBound: Int] /\ window.lowerBound <= window.upperBound
====
