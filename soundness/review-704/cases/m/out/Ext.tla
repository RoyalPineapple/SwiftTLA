---- MODULE Ext ----
EXTENDS Integers

VARIABLES x, y, z

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

vars == <<x, y, z>>

Init ==
    /\ x = -3
    /\ y = 2
    /\ z = 0

a ==
    /\ x < 3
    /\ x' = x + 1
    /\ z' = (IF z >= SwiftAbs(x + 1) - y THEN z ELSE SwiftAbs(x + 1) - y)
    /\ UNCHANGED y

b ==
    /\ y > -3
    /\ y' = (IF y - 1 <= SwiftAbs(x - 2) THEN y - 1 ELSE SwiftAbs(x - 2))
    /\ UNCHANGED <<x, z>>

c ==
    /\ SwiftAbs(IF x <= y THEN x ELSE y) <= 3 /\ z < 4
    /\ z' = SwiftAbs(z - (IF x >= y THEN x ELSE y))
    /\ UNCHANGED <<x, y>>

Next ==
    \/ a
    \/ b
    \/ c

Spec == Init /\ [][Next]_vars

zSmall == z <= 6

TypeOK ==
    /\ x \in Int
    /\ y \in Int
    /\ z \in Int
====
