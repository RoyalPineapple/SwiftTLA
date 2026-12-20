---- MODULE FixedGrid ----
EXTENDS FiniteSets, Integers

VARIABLES marks, count

vars == <<marks, count>>

Init ==
    /\ marks = [each \in {"top", "bottom"} |-> LET repeated == 0 IN [key \in 1..2 |-> repeated]]
    /\ count = (LET repeated2 == 0 IN [key2 \in {"top", "bottom"} |-> repeated2])

mark(row, column) ==
    /\ marks[row][column] = 0
    /\ marks' = [marks EXCEPT ![row] = [marks[row] EXCEPT ![column] = [count EXCEPT ![row] = count[row] + 1][row]]]
    /\ count' = [count EXCEPT ![row] = count[row] + 1]

mark_defined == \A row \in {"top", "bottom"} : \A column \in 1..2 : row \in DOMAIN marks /\ column \in DOMAIN marks[row] /\ (marks[row][column] = 0 => row \in DOMAIN count /\ row \in DOMAIN count /\ (row \in DOMAIN marks /\ row \in DOMAIN [count EXCEPT ![row] = count[row] + 1] /\ column \in DOMAIN marks[row] /\ row \in DOMAIN marks))

clear(row) ==
    /\ marks' = [marks EXCEPT ![row] = LET source == marks[row] IN [key3 \in DOMAIN source |-> LET each3 == source[key3] IN 0]]
    /\ count' = [count EXCEPT ![row] = 0]

clear_defined == \A row \in {"top", "bottom"} : row \in DOMAIN marks /\ (LET source == marks[row] IN \A key3 \in DOMAIN source : key3 \in DOMAIN source) /\ row \in DOMAIN marks /\ row \in DOMAIN count

Next ==
    \/ \E row \in {"top", "bottom"} : \E column \in 1..2 : mark(row, column)
    \/ \E row \in {"top", "bottom"} : clear(row)

Spec == Init /\ [][Next]_vars

fixed == DOMAIN count = {"top", "bottom"} /\ (\A each2 \in {marks[i] : i \in DOMAIN marks} : Cardinality(DOMAIN each2) = 2)

TypeOK ==
    /\ \A key4 \in DOMAIN marks : key4 \in {"top", "bottom"} /\ (\A key5 \in DOMAIN marks[key4] : key5 \in Int /\ marks[key4][key5] \in Int)
    /\ \A key6 \in DOMAIN count : key6 \in {"top", "bottom"} /\ count[key6] \in Int
====
