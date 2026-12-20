---- MODULE Tank ----
EXTENDS Integers

CONSTANTS capacity, open

CONSTANTS inlet, outlet

VARIABLES level, drained

step == 2

vars == <<level, drained>>

room == capacity - level

ASSUME 0 <= capacity

Init ==
    /\ level \in 0..capacity
    /\ drained = 0

fill ==
    /\ inlet \in open /\ room >= step
    /\ level' = level + step
    /\ UNCHANGED drained

drain ==
    /\ outlet \in open /\ level > 0
    /\ IF drained < 1 THEN level' = level - 1 /\ drained' = drained + 1 ELSE level' = level - 1 /\ UNCHANGED drained

Next ==
    \/ fill
    \/ drain

Spec == Init /\ [][Next]_vars

neverOverfull == level >= 0 /\ level <= capacity

TypeOK ==
    /\ level \in Int
    /\ drained \in Int
====
