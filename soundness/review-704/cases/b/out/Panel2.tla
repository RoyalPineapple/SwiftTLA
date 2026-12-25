---- MODULE Panel2 ----
EXTENDS Integers

VARIABLES u, n

vars == <<u, n>>

Init ==
    /\ u = [x |-> 0, position |-> "up"]
    /\ n = 0

u_up ==
    /\ u.position = "up"
    /\ LET __write == [u EXCEPT !.x = 1] IN u' = [__write EXCEPT !.position = "down"] /\ UNCHANGED n

u_down ==
    /\ u.position = "down"
    /\ LET __write2 == [u EXCEPT !.x = 0] IN u' = [__write2 EXCEPT !.position = "up"] /\ UNCHANGED n

press ==
    /\ ~ENABLED (u_up /\ ~UNCHANGED vars)
    /\ ~ENABLED (u_down /\ ~UNCHANGED vars)
    /\ n < 1
    /\ n' = n + 1
    /\ UNCHANGED u

Terminating ==
    /\ u.position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ press
    \/ u_up
    \/ u_down
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(u_up \/ u_down)

neverPressed == n = 0

TypeOK ==
    /\ u \in [x: Int, position: {"up", "down", "Done"}]
    /\ n \in Int
====
