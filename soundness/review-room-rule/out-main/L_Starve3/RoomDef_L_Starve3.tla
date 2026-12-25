---- MODULE RoomDef_L_Starve3 ----
EXTENDS L_Starve3, FiniteSets
\* The stuck-set rule. Boxes: "a_in", "a_out", "b_in", "b_out", "c_in", "c_out"
Cap == 1
B == 1..6
Q(k) == CASE k = 1 -> a_inbox [] k = 2 -> a_outbox [] k = 3 -> b_inbox [] k = 4 -> b_outbox [] k = 5 -> c_inbox [] k = 6 -> c_outbox
Present(k) == CASE k = 1 -> TRUE [] k = 2 -> TRUE [] k = 3 -> TRUE [] k = 4 -> TRUE [] k = 5 -> TRUE [] k = 6 -> TRUE
Drain(k) == CASE k = 1 -> a_receive [] k = 2 -> aSaid [] k = 3 -> b_receive [] k = 4 -> bSaid [] k = 5 -> c_receive [] k = 6 -> cSaid
\* The room the step that takes box k's front needs in box j (0: none).
Need(k, j) == CASE (k = 1 /\ j = 2) -> (IF Len(a_inbox) > 0 /\ DOMAIN Head(a_inbox) = {"ring"} THEN 1 ELSE 0) [] (k = 3 /\ j = 4) -> (IF Len(b_inbox) > 0 /\ DOMAIN Head(b_inbox) = {"ring"} THEN 1 ELSE 0) [] (k = 5 /\ j = 6) -> 1 [] (k = 2 /\ j = 3) -> 1 [] (k = 4 /\ j = 1) -> 1 [] (k = 6 /\ j = 1) -> 1 [] (k = 6 /\ j = 3) -> 1 [] OTHER -> 0
\* Room by the export's rule; the front of box k leaves before the step sends.
Room(k, j) == LET q == Len(Q(j)) - (IF j = k THEN 1 ELSE 0) IN q = 0 \/ q + Need(k, j) <= Cap
Lacks(k, j) == Need(k, j) > 0 /\ ~Room(k, j)
\* Greatest fixed point: boxes that hold a message whose step lacks room in a box of the set.
RECURSIVE Shrink(_)
Shrink(S) == LET T == {k \in S : Len(Q(k)) > 0 /\ \E j \in S : Lacks(k, j)} IN IF T = S THEN S ELSE Shrink(T)
StuckSet == Shrink(B)
NoStuckSet == StuckSet = {}
\* The same as a search over subsets (cross-check).
NoStuckSubset == ~\E S \in SUBSET B : S /= {} /\ \A k \in S : Len(Q(k)) > 0 /\ \E j \in S : Lacks(k, j)
SameRule == NoStuckSet <=> NoStuckSubset
\* Every nonempty box whose step can't run lacks room somewhere (else something else holds it: busy, refusal).
RoomExplains == \A k \in B : Len(Q(k)) > 0 /\ ~ENABLED Drain(k) => \E j \in B : Lacks(k, j)
\* And a box that lacks room can't run.
RoomBlocks == \A k \in B : Len(Q(k)) > 0 /\ (\E j \in B : Lacks(k, j)) => ~ENABLED Drain(k)
\* Once flagged, each box of the set stays in it.
StaysStuck == [][\A k \in StuckSet : (k \in StuckSet)']_vars
Lens == [k \in B |-> IF Present(k) THEN Len(Q(k)) ELSE -1]
Info == <<StuckSet /= {}, Lens, [k \in B |-> k \in StuckSet], [k \in B |-> Len(Q(k)) > 0 /\ ~ENABLED Drain(k)]>>
====
