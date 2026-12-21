---- MODULE WindowCheck ----
EXTENDS FiniteSets, Integers, Sequences, TLC

CONSTANT limit

VARIABLES row, seen

vars == <<row, seen>>

columns == [lowerBound |-> 1, upperBound |-> limit]

columns_defined == 1 <= limit

Init ==
    /\ row = <<>>
    /\ seen = <<>>

fill ==
    /\ Len(row) = 0
    /\ LET batch == [index2 \in 1..2 - 1 + 1 |-> LET index == 1 + index2 - 1 IN LET increment == index - 1 IN increment + 1] IN row' = row \o batch /\ seen' = 1 :> 2 @@ seen

Next == fill

Spec == Init /\ [][Next]_vars

consistent == LET expected == IF Len(row) = 0 THEN <<>> ELSE <<1, 2>> IN row = expected /\ (\A part \in SUBSET {row[i] : i \in DOMAIN row} : LET size == Cardinality(part) IN size <= Len(row))

valid_defined == columns_defined

valid == \A column \in columns.lowerBound..columns.upperBound : [](column >= 1 /\ Len(row) <= 2)

TypeOK ==
    /\ row \in Seq(Int)
    /\ \A key3 \in DOMAIN seen : key3 \in Int /\ seen[key3] \in Int
====
