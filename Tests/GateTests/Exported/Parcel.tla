---- MODULE Parcel ----
EXTENDS Integers

CONSTANTS large, medium, small

VARIABLES weight, size, paid

limit == 6

vars == <<weight, size, paid>>

price(size2, weight2) == IF weight2 > 0 THEN LET base == weight2 * 2 IN IF size2 = small THEN base ELSE IF weight2 > 3 THEN base + 5 ELSE base + 1 ELSE 0

due == LET full == price(size, weight) IN IF paid >= full THEN 0 ELSE full - paid

Init ==
    /\ weight = 0
    /\ size = small
    /\ paid = 0

load(more) ==
    /\ weight + more <= limit
    /\ weight' = weight + more
    /\ UNCHANGED <<size, paid>>

resize(next) ==
    /\ next /= size
    /\ size' = next
    /\ UNCHANGED <<weight, paid>>

pay ==
    /\ due > 0
    /\ paid' = paid + (IF due > 4 THEN 4 ELSE due)
    /\ UNCHANGED <<weight, size>>

Next ==
    \/ \E more \in 1..2 : load(more)
    \/ \E next \in {small, medium, large} : resize(next)
    \/ pay

Spec == Init /\ [][Next]_vars

neverOverpaid == paid <= price(large, limit)

dueIsWhatIsLeft == due = 0 \/ paid + due = price(size, weight)

TypeOK ==
    /\ weight \in Int
    /\ size \in {small, medium, large}
    /\ paid \in Int
====
