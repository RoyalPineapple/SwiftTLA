---- MODULE SayHall ----
EXTENDS Integers

VARIABLES w, heard, n

vars == <<w, heard, n>>

Init ==
    /\ w = [s |-> 0, position |-> "a"]
    /\ heard = 0
    /\ n = 0

w_a ==
    /\ w.position = "a"
    /\ LET __write == [w EXCEPT !.s = 1] IN LET o == [said |-> <<>>] IN w' = [__write EXCEPT !.position = "b"] /\ heard' = heard + 1 /\ UNCHANGED n

w_b ==
    /\ w.position = "b"
    /\ LET __write2 == [w EXCEPT !.s = 2] IN w' = [__write2 EXCEPT !.position = "Done"] /\ UNCHANGED <<heard, n>>

press ==
    /\ ~ENABLED (w_a /\ ~UNCHANGED vars)
    /\ ~ENABLED (w_b /\ ~UNCHANGED vars)
    /\ w.s = 1
    /\ n' = n + 1
    /\ UNCHANGED <<w, heard>>

Terminating ==
    /\ w.position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ press
    \/ w_a
    \/ w_b
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(w_a \/ w_b)

TypeOK ==
    /\ w \in [s: Int, position: {"a", "b", "Done"}]
    /\ heard \in Int
    /\ n \in Int
====
