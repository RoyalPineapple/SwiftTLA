---- MODULE M_Br ----
EXTENDS Integers, Sequences

VARIABLES phase, ringAt, position, requestedEffects

vars == <<phase, ringAt, position, requestedEffects>>

Init ==
    /\ phase = 0
    /\ ringAt = -1
    /\ position = "step"
    /\ requestedEffects = <<>>

ring ==
    /\ ringAt = -1
    /\ ringAt' = phase
    /\ requestedEffects' = Append(<<>>, [done |-> <<>>])
    /\ UNCHANGED <<phase, position>>

step ==
    /\ position = "step"
    /\ phase < 2
    /\ IF phase = 1 THEN phase' = phase + 1 /\ position' = "step" /\ requestedEffects' = Append(<<>>, [done |-> <<>>]) /\ UNCHANGED ringAt ELSE phase' = phase + 1 /\ position' = "step" /\ requestedEffects' = <<>> /\ UNCHANGED ringAt

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ ring
    \/ step
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(step /\ (~UNCHANGED <<phase, ringAt, position>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ phase \in Int
    /\ ringAt \in Int
    /\ position \in {"step", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position2 \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position2] = {"done"} THEN requestedEffects[position2].done = <<>> ELSE FALSE)
====
