---- MODULE ZZPanel ----
EXTENDS Integers

CONSTANTS blue, green, red

VARIABLES n, light

vars == <<n, light>>

Init ==
    /\ n = 0
    /\ light = red

press ==
    /\ n < 2
    /\ LET argument == n + 1 IN \E each \in {FALSE, TRUE} : IF each THEN \E c \in {red, green, blue} : n' = n + 1 /\ light' = c ELSE n' = n + 1 /\ UNCHANGED light

Next == press

Spec == Init /\ [][Next]_vars

bounded == n <= 2

isBlue == light = blue

isBlue_unreached == ~isBlue

TypeOK ==
    /\ n \in Int
    /\ light \in {red, green, blue}
====
