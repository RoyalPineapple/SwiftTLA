---- MODULE DigitsSkipping ----
EXTENDS Integers

VARIABLES threes, ones

vars == <<threes, ones>>

Init ==
    /\ threes = 0
    /\ ones = 0

tick ==
    /\ threes * 3 + ones < 8
    /\ IF ones = 2 THEN threes' = threes + 1 /\ ones' = 0 ELSE ones' = ones + 1 /\ UNCHANGED threes

Next == tick

Spec == Init /\ [][Next]_vars /\ WF_vars(tick)

asTally_target == INSTANCE Tally WITH limit <- 12, count <- threes * 4 + ones

asTally == asTally_target!Spec

TypeOK ==
    /\ threes \in Int
    /\ ones \in Int
====
