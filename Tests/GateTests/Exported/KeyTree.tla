---- MODULE KeyTree ----
EXTENDS Integers, Sequences

VARIABLE tree

RECURSIVE placing(_, _)

placing(branch, value) == IF branch.tag = "leaf" THEN [tag |-> "node", values |-> <<[tag |-> "leaf"], value, [tag |-> "leaf"]>>] ELSE LET left == branch.values[1] IN LET key == branch.values[2] IN LET right == branch.values[3] IN IF value < key THEN [tag |-> "node", values |-> <<placing(left, value), key, right>>] ELSE IF key < value THEN [tag |-> "node", values |-> <<left, key, placing(right, value)>>] ELSE branch

RECURSIVE placing_defined(_, _)

placing_defined(branch, value) == branch.tag = "leaf" \/ (branch.tag = "node" /\ (LET left == branch.values[1] IN branch.tag = "node" /\ (LET key == branch.values[2] IN branch.tag = "node" /\ (LET right == branch.values[3] IN IF value < key THEN placing_defined(left, value) ELSE key < value => placing_defined(right, value)))))

RECURSIVE size(_)

size(branch) == IF branch.tag = "leaf" THEN 0 ELSE LET left2 == branch.values[1] IN LET right2 == branch.values[3] IN size(left2) + 1 + size(right2)

RECURSIVE size_defined(_)

size_defined(branch) == branch.tag = "leaf" \/ (branch.tag = "node" /\ (LET left2 == branch.values[1] IN branch.tag = "node" /\ (LET right2 == branch.values[3] IN size_defined(left2) /\ size_defined(right2))))

Init == tree = [tag |-> "leaf"]

insert(key) == tree' = placing(tree, key)

insert_defined == \A key \in 1..3 : placing_defined(tree, key)

Next == \E key \in 1..3 : insert(key)

Spec == Init /\ [][Next]_tree

atMostThreeKeys_defined == size_defined(tree)

atMostThreeKeys == size(tree) <= 3

RECURSIVE IsRecursiveValue(_)

IsRecursiveValue(item2) == IF item2.tag = "leaf" THEN DOMAIN item2 = {"tag"} ELSE IF item2.tag = "node" THEN DOMAIN item2 = {"tag", "values"} /\ Len(item2.values) = 3 /\ IsRecursiveValue(item2.values[1]) /\ item2.values[2] \in Int /\ IsRecursiveValue(item2.values[3]) ELSE FALSE

TypeOK == IsRecursiveValue(tree)
====
