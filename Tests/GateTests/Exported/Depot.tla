---- MODULE Depot ----
EXTENDS Integers

CONSTANTS large, small

VARIABLES shelf, sent

vars == <<shelf, sent>>

needed == IF shelf.parcel.size = large THEN 2 ELSE 1

Init ==
    /\ shelf = [parcel |-> [size |-> small, stamps |-> 0], full |-> FALSE]
    /\ sent = {}

place(size) ==
    /\ ~shelf.full
    /\ shelf' = [parcel |-> [size |-> size, stamps |-> 0], full |-> TRUE]
    /\ UNCHANGED sent

stamp ==
    /\ shelf.full /\ shelf.parcel.stamps < needed
    /\ shelf' = [shelf EXCEPT !.parcel = [shelf.parcel EXCEPT !.stamps = shelf.parcel.stamps + 1]]
    /\ UNCHANGED sent

send ==
    /\ shelf.full /\ shelf.parcel.stamps = needed
    /\ \E __write \in {[shelf EXCEPT !.full = FALSE]} : shelf' = [__write EXCEPT !.parcel = [__write.parcel EXCEPT !.stamps = 0]] /\ sent' = sent \union {shelf.parcel}

Next ==
    \/ \E size \in {small, large} : place(size)
    \/ stamp
    \/ send

Spec == Init /\ [][Next]_vars

sentParcelsAreStamped == \A each \in sent : each.stamps = (IF each.size = large THEN 2 ELSE 1)

anEmptyShelfHasNoStamps == shelf.full \/ shelf.parcel.stamps = 0

TypeOK ==
    /\ shelf \in [parcel: [size: {small, large}, stamps: Int], full: BOOLEAN]
    /\ sent \in SUBSET [size: {small, large}, stamps: Int]
====
