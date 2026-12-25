---- MODULE ZZPanelHolder ----
EXTENDS Integers

CONSTANTS blue, green, red

VARIABLES p, k

vars == <<p, k>>

Init ==
    /\ p = [n |-> 0, light |-> red]
    /\ k = 0

go ==
    /\ p.n < 2
    /\ LET __write == [p EXCEPT !.n = p.n + 1] IN LET argument == __write.n IN \E each \in {FALSE, TRUE} : IF each THEN \E c \in {red, green, blue} : p' = [__write EXCEPT !.light = c] /\ k' = k + 1 ELSE p' = __write /\ k' = k + 1

Next == go

Spec == Init /\ [][Next]_vars

p_bounded == p.n <= 2

p_isBlue == p.light = blue

p_isBlue_unreached == ~p_isBlue

TypeOK ==
    /\ p \in [n: Int, light: {red, green, blue}]
    /\ k \in Int
====
