---- MODULE Job3 ----
EXTENDS Integers, Sequences

VARIABLES step, position, requestedEffects

vars == <<step, position, requestedEffects>>

Init ==
    /\ step = 0
    /\ position = "begin"
    /\ requestedEffects = <<>>

begin ==
    /\ position = "begin"
    /\ step' = 1
    /\ position' = "end"
    /\ requestedEffects' = Append(<<>>, [began |-> <<>>])

end ==
    /\ position = "end"
    /\ step' = 2
    /\ position' = "Done"
    /\ requestedEffects' = Append(<<>>, [ended |-> <<>>])

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ begin
    \/ end
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((begin \/ end) /\ (~UNCHANGED <<step, position>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ step \in Int
    /\ position \in {"begin", "end", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"began"} THEN requestedEffects[position2].began = <<>> ELSE IF DOMAIN requestedEffects[position2] = {"ended"} THEN requestedEffects[position2].ended = <<>> ELSE FALSE)
====
