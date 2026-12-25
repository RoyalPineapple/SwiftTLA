---- MODULE Busy ----
EXTENDS Integers, Sequences

VARIABLES x, y, budget, position, requestedEffects

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

SwiftRem(a, b) == a - b * SwiftDiv(a, b)

vars == <<x, y, budget, position, requestedEffects>>

Init ==
    /\ x = 0
    /\ y = 0
    /\ budget = 0
    /\ position = "drift"
    /\ requestedEffects = <<>>

fuel ==
    /\ budget < 2
    /\ budget' = budget + 1
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<x, y, position>>

flip ==
    /\ y < 3
    /\ y' = y + 1
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<x, budget, position>>

drift ==
    /\ position = "drift"
    /\ budget > 0
    /\ x' = SwiftRem(x + 1, 4)
    /\ budget' = budget - 1
    /\ position' = "drift"
    /\ requestedEffects' = Append(<<>>, [moved |-> [x |-> SwiftRem(x + 1, 4)]])
    /\ UNCHANGED y

drift_defined == position = "drift" => (budget > 0 => 4 /= 0)

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ fuel
    \/ flip
    \/ drift
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(drift /\ (~UNCHANGED <<x, y, budget, position>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ x \in Int
    /\ y \in Int
    /\ budget \in Int
    /\ position \in {"drift", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"moved"} THEN requestedEffects[position2].moved \in [x: Int] ELSE FALSE)
====
