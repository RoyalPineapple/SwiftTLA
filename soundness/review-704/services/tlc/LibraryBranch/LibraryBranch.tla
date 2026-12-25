---- MODULE LibraryBranch ----
EXTENDS Integers

CONSTANTS bottom, history, missing, poetry, top

VARIABLE visit

Init == visit = [visits |-> 0, found |-> FALSE, missed |-> FALSE]

go ==
    /\ visit.visits < 2
    /\ LET __write == [visit EXCEPT !.visits = visit.visits + 1] IN LET argument == __write.visits IN \E open \in {FALSE, TRUE} : IF open THEN LET argument2 == poetry IN \E shelf \in {top, bottom, missing} : LET __write2 == [__write EXCEPT !.found = shelf /= missing] IN visit' = [__write2 EXCEPT !.missed = shelf = missing] ELSE visit' = __write

Next == go

Spec == Init /\ [][Next]_visit

visit_canFind == visit.found

visit_canFind_unreached == ~visit_canFind

visit_canMiss == visit.missed

visit_canMiss_unreached == ~visit_canMiss

visit_notBoth == ~(visit.found /\ visit.missed)

canFind == visit.found

canFind_unreached == ~canFind

canMiss == visit.missed

canMiss_unreached == ~canMiss

TypeOK == visit \in [visits: Int, found: BOOLEAN, missed: BOOLEAN]
====
