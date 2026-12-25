---- MODULE RoomDef_C_BusyOnce ----
EXTENDS C_BusyOnce, FiniteSets
CONSTANTS M_Once1
\* The stuck-set rule. Boxes: "ms_in_M_Once1", "ms_out_M_Once1"
Cap == 1
B == 1..2
Q(k) == CASE k = 1 -> (IF M_Once1 \in DOMAIN ms_inbox THEN ms_inbox[M_Once1] ELSE <<>>) [] k = 2 -> (IF M_Once1 \in DOMAIN ms_outbox THEN ms_outbox[M_Once1] ELSE <<>>)
Present(k) == CASE k = 1 -> M_Once1 \in DOMAIN ms [] k = 2 -> M_Once1 \in DOMAIN ms
Drain(k) == CASE k = 1 -> ms_receive(M_Once1) [] k = 2 -> memberSaid(M_Once1)
\* The room the step that takes box k's front needs in box j (0: none).
Need(k, j) == CASE (k = 1 /\ j = 2) -> 1 [] (k = 2 /\ j = 1) -> 1 [] OTHER -> 0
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
