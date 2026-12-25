---- MODULE RoomDef_C_DrainBig ----
EXTENDS C_DrainBig, FiniteSets
CONSTANTS M_NNN1, M_NNN2, M_NNN3
\* The stuck-set rule. Boxes: "xs_in_M_NNN1", "xs_out_M_NNN1", "xs_in_M_NNN2", "xs_out_M_NNN2", "xs_in_M_NNN3", "xs_out_M_NNN3", "ys_in_M_NNN1", "ys_out_M_NNN1", "ys_in_M_NNN2", "ys_out_M_NNN2", "ys_in_M_NNN3", "ys_out_M_NNN3"
Cap == 1
B == 1..12
Q(k) == CASE k = 1 -> (IF M_NNN1 \in DOMAIN xs_inbox THEN xs_inbox[M_NNN1] ELSE <<>>) [] k = 2 -> (IF M_NNN1 \in DOMAIN xs_outbox THEN xs_outbox[M_NNN1] ELSE <<>>) [] k = 3 -> (IF M_NNN2 \in DOMAIN xs_inbox THEN xs_inbox[M_NNN2] ELSE <<>>) [] k = 4 -> (IF M_NNN2 \in DOMAIN xs_outbox THEN xs_outbox[M_NNN2] ELSE <<>>) [] k = 5 -> (IF M_NNN3 \in DOMAIN xs_inbox THEN xs_inbox[M_NNN3] ELSE <<>>) [] k = 6 -> (IF M_NNN3 \in DOMAIN xs_outbox THEN xs_outbox[M_NNN3] ELSE <<>>) [] k = 7 -> (IF M_NNN1 \in DOMAIN ys_inbox THEN ys_inbox[M_NNN1] ELSE <<>>) [] k = 8 -> (IF M_NNN1 \in DOMAIN ys_outbox THEN ys_outbox[M_NNN1] ELSE <<>>) [] k = 9 -> (IF M_NNN2 \in DOMAIN ys_inbox THEN ys_inbox[M_NNN2] ELSE <<>>) [] k = 10 -> (IF M_NNN2 \in DOMAIN ys_outbox THEN ys_outbox[M_NNN2] ELSE <<>>) [] k = 11 -> (IF M_NNN3 \in DOMAIN ys_inbox THEN ys_inbox[M_NNN3] ELSE <<>>) [] k = 12 -> (IF M_NNN3 \in DOMAIN ys_outbox THEN ys_outbox[M_NNN3] ELSE <<>>)
Present(k) == CASE k = 1 -> M_NNN1 \in DOMAIN xs [] k = 2 -> M_NNN1 \in DOMAIN xs [] k = 3 -> M_NNN2 \in DOMAIN xs [] k = 4 -> M_NNN2 \in DOMAIN xs [] k = 5 -> M_NNN3 \in DOMAIN xs [] k = 6 -> M_NNN3 \in DOMAIN xs [] k = 7 -> M_NNN1 \in DOMAIN ys [] k = 8 -> M_NNN1 \in DOMAIN ys [] k = 9 -> M_NNN2 \in DOMAIN ys [] k = 10 -> M_NNN2 \in DOMAIN ys [] k = 11 -> M_NNN3 \in DOMAIN ys [] k = 12 -> M_NNN3 \in DOMAIN ys
Drain(k) == CASE k = 1 -> xs_receive(M_NNN1) [] k = 2 -> xSaid(M_NNN1) [] k = 3 -> xs_receive(M_NNN2) [] k = 4 -> xSaid(M_NNN2) [] k = 5 -> xs_receive(M_NNN3) [] k = 6 -> xSaid(M_NNN3) [] k = 7 -> ys_receive(M_NNN1) [] k = 8 -> ySaid(M_NNN1) [] k = 9 -> ys_receive(M_NNN2) [] k = 10 -> ySaid(M_NNN2) [] k = 11 -> ys_receive(M_NNN3) [] k = 12 -> ySaid(M_NNN3)
\* The room the step that takes box k's front needs in box j (0: none).
Need(k, j) == CASE (k = 1 /\ j = 2) -> 1 [] (k = 7 /\ j = 8) -> 1 [] (k = 2 /\ j = 7) -> 1 [] (k = 3 /\ j = 4) -> 1 [] (k = 9 /\ j = 10) -> 1 [] (k = 4 /\ j = 9) -> 1 [] (k = 5 /\ j = 6) -> 1 [] (k = 11 /\ j = 12) -> 1 [] (k = 6 /\ j = 11) -> 1 [] OTHER -> 0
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
