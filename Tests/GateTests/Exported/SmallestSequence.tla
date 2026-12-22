---- MODULE SmallestSequence ----
EXTENDS Integers, Sequences

VARIABLE selected

Init == selected = <<>>

pick == selected' = (LET candidates == {each \in {<<1>>, <<0, 9, 2>>, <<0, 9>>} : TRUE} IN CHOOSE first2 \in candidates : \A other3 \in candidates : (\E index4 \in DOMAIN first2 \intersect DOMAIN other3 : first2[index4] < other3[index4] /\ (\A earlier5 \in 1..index4 - 1 : first2[earlier5] = other3[earlier5])) \/ (DOMAIN first2 \subseteq DOMAIN other3 /\ (\A index4 \in DOMAIN first2 \intersect DOMAIN other3 : first2[index4] = other3[index4])))

pick_defined == {each \in {<<1>>, <<0, 9, 2>>, <<0, 9>>} : TRUE} /= {}

Next == pick

Spec == Init /\ [][Next]_selected

least == Len(selected) = 0 \/ selected = <<0, 9>>

TypeOK == selected \in Seq(Int)
====
