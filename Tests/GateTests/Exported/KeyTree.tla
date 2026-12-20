---- MODULE KeyTree ----
EXTENDS Integers

VARIABLE tree

RECURSIVE placing(_, _)

placing(branch, value) == IF DOMAIN branch = {"leaf"} THEN [node |-> [value0 |-> [leaf |-> <<>>], value1 |-> value, value2 |-> [leaf |-> <<>>]]] ELSE LET left == branch.node.value0 IN LET key == branch.node.value1 IN LET right == branch.node.value2 IN IF value < key THEN [node |-> [value0 |-> placing(left, value), value1 |-> key, value2 |-> right]] ELSE IF key < value THEN [node |-> [value0 |-> left, value1 |-> key, value2 |-> placing(right, value)]] ELSE branch

RECURSIVE placing_defined(_, _)

placing_defined(branch, value) == DOMAIN branch = {"leaf"} \/ (DOMAIN branch = {"node"} /\ (LET left == branch.node.value0 IN DOMAIN branch = {"node"} /\ (LET key == branch.node.value1 IN DOMAIN branch = {"node"} /\ (LET right == branch.node.value2 IN IF value < key THEN placing_defined(left, value) ELSE key < value => placing_defined(right, value)))))

RECURSIVE size(_)

size(branch) == IF DOMAIN branch = {"leaf"} THEN 0 ELSE LET left2 == branch.node.value0 IN LET right2 == branch.node.value2 IN size(left2) + 1 + size(right2)

RECURSIVE size_defined(_)

size_defined(branch) == DOMAIN branch = {"leaf"} \/ (DOMAIN branch = {"node"} /\ (LET left2 == branch.node.value0 IN DOMAIN branch = {"node"} /\ (LET right2 == branch.node.value2 IN size_defined(left2) /\ size_defined(right2))))

Init == tree = [leaf |-> <<>>]

insert(key) == tree' = placing(tree, key)

insert_defined == \A key \in 1..3 : placing_defined(tree, key)

Next == \E key \in 1..3 : insert(key)

Spec == Init /\ [][Next]_tree

atMostThreeKeys_defined == size_defined(tree)

atMostThreeKeys == size(tree) <= 3

RECURSIVE IsRecursiveValue(_)

IsRecursiveValue(item2) == IF DOMAIN item2 = {"leaf"} THEN item2.leaf = <<>> ELSE IF DOMAIN item2 = {"node"} THEN IsRecursiveValue(item2.node.value0) /\ item2.node.value1 \in Int /\ IsRecursiveValue(item2.node.value2) ELSE FALSE

TypeOK == IsRecursiveValue(tree)
====
