---- MODULE SayWalk ----
EXTENDS Integers, Sequences

VARIABLES s, position, requestedEffects

vars == <<s, position, requestedEffects>>

Init ==
    /\ s = 0
    /\ position = "a"
    /\ requestedEffects = <<>>

a ==
    /\ position = "a"
    /\ s' = 1
    /\ position' = "b"
    /\ requestedEffects' = Append(<<>>, [said |-> <<>>])

b ==
    /\ position = "b"
    /\ s' = 2
    /\ position' = "Done"
    /\ requestedEffects' = <<>>

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ a
    \/ b
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((a \/ b) /\ (~UNCHANGED <<s, position>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ s \in Int
    /\ position \in {"a", "b", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"said"} THEN requestedEffects[position2].said = <<>> ELSE FALSE)
====
