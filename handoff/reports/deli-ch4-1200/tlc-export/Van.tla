---- MODULE Van ----
EXTENDS Integers, Sequences

VARIABLES called, stopsMade, position_route, position_drive, requestedEffects

vars == <<called, stopsMade, position_route, position_drive, requestedEffects>>

Init ==
    /\ called = FALSE
    /\ stopsMade = 0
    /\ position_route = "serveAnother"
    /\ position_drive = "arrive"
    /\ requestedEffects = <<>>

call ==
    /\ ~called
    /\ called' = TRUE
    /\ stopsMade' = 0
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<position_route, position_drive>>

serveAnother ==
    /\ position_route = "serveAnother"
    /\ called /\ stopsMade < 2
    /\ stopsMade' = stopsMade + 1
    /\ position_route' = "serveAnother"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<called, position_drive>>

arrive ==
    /\ position_drive = "arrive"
    /\ called /\ stopsMade >= 1
    /\ called' = FALSE
    /\ position_drive' = "arrive"
    /\ requestedEffects' = Append(<<>>, [arrived |-> <<>>])
    /\ UNCHANGED <<stopsMade, position_route>>

Terminating ==
    /\ position_route = "Done"
    /\ position_drive = "Done"
    /\ UNCHANGED vars

Next ==
    \/ call
    \/ serveAnother
    \/ arrive
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(serveAnother /\ (~UNCHANGED <<called, stopsMade, position_route, position_drive>> \/ requestedEffects' /= <<>>)) /\ WF_vars(arrive /\ (~UNCHANGED <<called, stopsMade, position_route, position_drive>> \/ requestedEffects' /= <<>>))

TypeOK ==
    /\ called \in BOOLEAN
    /\ stopsMade \in Int
    /\ position_route \in {"serveAnother", "Done"}
    /\ position_drive \in {"arrive", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"arrived"} THEN requestedEffects[position].arrived = <<>> ELSE FALSE)
====
