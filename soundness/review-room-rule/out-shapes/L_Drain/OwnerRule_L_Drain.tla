---- MODULE OwnerRule_L_Drain ----
EXTENDS RoomDef_L_Drain
\* The proposal read at owner granularity: boxes 1 a_in (owner a), 2 a_out (owner top), 3 b_in (owner b), 4 b_out (owner top).
Owner(k) == CASE k = 1 -> "a" [] k = 2 -> "top" [] k = 3 -> "b" [] k = 4 -> "top"
Owners == {"a", "b", "top"}
OwnerStuck == \E S \in SUBSET Owners : S /= {} /\ \A o \in S : \E k \in B : Owner(k) = o /\ Len(Q(k)) > 0 /\ \E j \in B : Owner(j) \in S /\ Lacks(k, j)
NoOwnerStuck == ~OwnerStuck
====
