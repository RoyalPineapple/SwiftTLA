---- MODULE LibraryVisit ----
EXTENDS Integers

CONSTANTS bottom, history, missing, poetry, top

VARIABLES visits, found, missed

vars == <<visits, found, missed>>

Init ==
    /\ visits = 0
    /\ found = FALSE
    /\ missed = FALSE

visit ==
    /\ visits < 2
    /\ LET argument == visits + 1 IN \E open \in {FALSE, TRUE} : IF open THEN LET argument2 == poetry IN \E shelf \in {top, bottom, missing} : visits' = visits + 1 /\ found' = (shelf /= missing) /\ missed' = (shelf = missing) ELSE visits' = visits + 1 /\ UNCHANGED <<found, missed>>

Next == visit

Spec == Init /\ [][Next]_vars

canFind == found

canFind_unreached == ~canFind

canMiss == missed

canMiss_unreached == ~canMiss

notBoth == ~(found /\ missed)

TypeOK ==
    /\ visits \in Int
    /\ found \in BOOLEAN
    /\ missed \in BOOLEAN
====
