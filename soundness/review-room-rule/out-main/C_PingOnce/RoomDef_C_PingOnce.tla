---- MODULE RoomDef_C_PingOnce ----
EXTENDS C_PingOnce, FiniteSets
CONSTANTS M_NNN1, M_NNN2, M_NNN3, M_Busy1, M_Once1
\* The stuck-set rule. Boxes: "ms_in_M_NNN1", "ms_out_M_NNN1", "ms_in_M_NNN2", "ms_out_M_NNN2", "ms_in_M_NNN3", "ms_out_M_NNN3", "ms_in_M_Busy1", "ms_out_M_Busy1", "ms_in_M_Once1", "ms_out_M_Once1"
Cap == 1
B == 1..10
Q(k) == CASE k = 1 -> (IF M_NNN1 \in DOMAIN ms_inbox THEN ms_inbox[M_NNN1] ELSE <<>>) [] k = 2 -> (IF M_NNN1 \in DOMAIN ms_outbox THEN ms_outbox[M_NNN1] ELSE <<>>) [] k = 3 -> (IF M_NNN2 \in DOMAIN ms_inbox THEN ms_inbox[M_NNN2] ELSE <<>>) [] k = 4 -> (IF M_NNN2 \in DOMAIN ms_outbox THEN ms_outbox[M_NNN2] ELSE <<>>) [] k = 5 -> (IF M_NNN3 \in DOMAIN ms_inbox THEN ms_inbox[M_NNN3] ELSE <<>>) [] k = 6 -> (IF M_NNN3 \in DOMAIN ms_outbox THEN ms_outbox[M_NNN3] ELSE <<>>) [] k = 7 -> (IF M_Busy1 \in DOMAIN ms_inbox THEN ms_inbox[M_Busy1] ELSE <<>>) [] k = 8 -> (IF M_Busy1 \in DOMAIN ms_outbox THEN ms_outbox[M_Busy1] ELSE <<>>) [] k = 9 -> (IF M_Once1 \in DOMAIN ms_inbox THEN ms_inbox[M_Once1] ELSE <<>>) [] k = 10 -> (IF M_Once1 \in DOMAIN ms_outbox THEN ms_outbox[M_Once1] ELSE <<>>)
Present(k) == CASE k = 1 -> M_NNN1 \in DOMAIN ms [] k = 2 -> M_NNN1 \in DOMAIN ms [] k = 3 -> M_NNN2 \in DOMAIN ms [] k = 4 -> M_NNN2 \in DOMAIN ms [] k = 5 -> M_NNN3 \in DOMAIN ms [] k = 6 -> M_NNN3 \in DOMAIN ms [] k = 7 -> M_Busy1 \in DOMAIN ms [] k = 8 -> M_Busy1 \in DOMAIN ms [] k = 9 -> M_Once1 \in DOMAIN ms [] k = 10 -> M_Once1 \in DOMAIN ms
Drain(k) == CASE k = 1 -> ms_receive(M_NNN1) [] k = 2 -> memberSaid(M_NNN1) [] k = 3 -> ms_receive(M_NNN2) [] k = 4 -> memberSaid(M_NNN2) [] k = 5 -> ms_receive(M_NNN3) [] k = 6 -> memberSaid(M_NNN3) [] k = 7 -> ms_receive(M_Busy1) [] k = 8 -> memberSaid(M_Busy1) [] k = 9 -> ms_receive(M_Once1) [] k = 10 -> memberSaid(M_Once1)
\* The room the step that takes box k's front needs in box j (0: none).
Need(k, j) == CASE (k = 1 /\ j = 2) -> 1 [] (k = 2 /\ j = 1) -> 0 [] (k = 3 /\ j = 4) -> 1 [] (k = 4 /\ j = 3) -> 0 [] (k = 5 /\ j = 6) -> 1 [] (k = 6 /\ j = 5) -> 0 [] (k = 7 /\ j = 8) -> 1 [] (k = 8 /\ j = 7) -> 0 [] (k = 9 /\ j = 10) -> 1 [] (k = 10 /\ j = 9) -> 0 [] OTHER -> 0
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
