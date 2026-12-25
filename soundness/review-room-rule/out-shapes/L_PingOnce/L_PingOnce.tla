---- MODULE L_PingOnce ----
EXTENDS Integers, Sequences

VARIABLES m, t, answered, m_outbox, m_inbox

vars == <<m, t, answered, m_outbox, m_inbox>>

Init ==
    /\ m = [rung |-> FALSE]
    /\ t = FALSE
    /\ answered = FALSE
    /\ m_outbox = <<>>
    /\ m_inbox = <<>>

tick ==
    /\ t' = (~t)
    /\ UNCHANGED <<m, answered, m_outbox, m_inbox>>

poke ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ m_inbox' = Append(m_inbox, [ring |-> <<>>])
    /\ UNCHANGED <<m, t, answered, m_outbox>>

memberSaid ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN IF ~answered THEN answered' = TRUE /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, answered, m_inbox>>

memberSaid_defined == Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1 => (Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>>))

m_receive ==
    /\ Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, answered>>

m_receive_defined == Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1 => (Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>>))

Next ==
    \/ tick
    \/ poke
    \/ memberSaid
    \/ m_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(memberSaid) /\ WF_vars(m_receive)

NoQueueOverfill == Len(m_outbox) <= 1 /\ Len(m_inbox) <= 1

m_outbox_takes ==
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN IF ~answered THEN answered' = TRUE /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, answered, m_inbox>>

m_inbox_takes ==
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, answered>>

NoUnacceptedMessage ==
    /\ m_outbox = <<>> \/ ENABLED m_outbox_takes
    /\ m_inbox = <<>> \/ ENABLED m_inbox_takes

NoStuckMailbox == m_outbox /= <<>> \/ m_inbox /= <<>> => ENABLED (tick \/ poke \/ memberSaid \/ m_receive)

TypeOK ==
    /\ m \in [rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ answered \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position \in DOMAIN m_outbox : IF DOMAIN m_outbox[position] = {"done"} THEN m_outbox[position].done = <<>> ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position2 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position2] = {"ring"} THEN m_inbox[position2].ring = <<>> ELSE FALSE)
====
