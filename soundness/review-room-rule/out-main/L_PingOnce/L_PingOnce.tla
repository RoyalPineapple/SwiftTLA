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

poke == LET m_inbox_before == m_inbox IN (Len(m_inbox_before) = 0 \/ (Len(Append(m_inbox, [ring |-> <<>>])) <= Len(m_inbox_before) \/ Len(Append(m_inbox, [ring |-> <<>>])) <= 1)) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t, answered, m_outbox>>

memberSaid == LET m_outbox_before == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_outbox) > 0 /\ (LET reply == m_outbox[0 + 1] IN LET output == reply IN IF ~answered THEN (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(Append(m_inbox, [ring |-> <<>>])) <= Len(m_inbox_before2) \/ Len(Append(m_inbox, [ring |-> <<>>])) <= 1)) /\ answered' = TRUE /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>> ELSE (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(m_inbox) <= Len(m_inbox_before2) \/ Len(m_inbox) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, answered, m_inbox>>)

memberSaid_defined == LET m_outbox_before == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>>)

m_receive == LET m_outbox_before2 == m_outbox IN LET m_inbox_before3 == m_inbox IN Len(m_inbox) > 0 /\ (LET message == m_inbox[0 + 1] IN (Len(m_outbox_before2) = 0 \/ (Len(Append(m_outbox, [done |-> <<>>])) <= Len(m_outbox_before2) \/ Len(Append(m_outbox, [done |-> <<>>])) <= 1)) /\ (Len(m_inbox_before3) = 0 \/ (Len(Tail(m_inbox)) <= Len(m_inbox_before3) \/ Len(Tail(m_inbox)) <= 1)) /\ m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, answered>>)

m_receive_defined == LET m_outbox_before2 == m_outbox IN LET m_inbox_before3 == m_inbox IN Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>>)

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

TypeOK ==
    /\ m \in [rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ answered \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position \in DOMAIN m_outbox : IF DOMAIN m_outbox[position] = {"done"} THEN m_outbox[position].done = <<>> ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position2 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position2] = {"ring"} THEN m_inbox[position2].ring = <<>> ELSE FALSE)
====
