---- MODULE G_LOnce ----
EXTENDS Integers, Sequences

VARIABLES m, t, echoed, m_outbox, m_inbox

vars == <<m, t, echoed, m_outbox, m_inbox>>

Init ==
    /\ m = [rung |-> FALSE]
    /\ t = FALSE
    /\ echoed = FALSE
    /\ m_outbox = <<>>
    /\ m_inbox = <<>>

tick ==
    /\ t' = (~t)
    /\ UNCHANGED <<m, echoed, m_outbox, m_inbox>>

poke ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ m_inbox' = Append(m_inbox, [ring |-> <<>>])
    /\ UNCHANGED <<m, t, echoed, m_outbox>>

mSaid ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN IF ~echoed THEN echoed' = TRUE /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, echoed, m_inbox>>

mSaid_defined == Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1 => (Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>>))

m_receive ==
    /\ Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, echoed>>

m_receive_defined == Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1 => (Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>>))

Next ==
    \/ tick
    \/ poke
    \/ mSaid
    \/ m_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(mSaid) /\ WF_vars(m_receive)

NoQueueOverfill == Len(m_outbox) <= 1 /\ Len(m_inbox) <= 1

m_outbox_takes ==
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN IF ~echoed THEN echoed' = TRUE /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, echoed, m_inbox>>

m_inbox_takes ==
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, echoed>>

NoUnacceptedMessage ==
    /\ m_outbox = <<>> \/ ENABLED m_outbox_takes
    /\ m_inbox = <<>> \/ ENABLED m_inbox_takes

StuckMailboxes0 == {i \in 1..2 : (i = 1 /\ (m_outbox /= <<>> /\ ENABLED m_outbox_takes /\ ~(Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1))) \/ (i = 2 /\ (m_inbox /= <<>> /\ ENABLED m_inbox_takes /\ ~(Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1)))}

StuckMailboxes1 == {i \in StuckMailboxes0 : (i = 1 /\ (~(Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1) /\ 2 \in StuckMailboxes0)) \/ (i = 2 /\ (~(Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1) /\ 1 \in StuckMailboxes0))}

StuckMailboxes2 == {i \in StuckMailboxes1 : (i = 1 /\ (~(Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1) /\ 2 \in StuckMailboxes1)) \/ (i = 2 /\ (~(Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1) /\ 1 \in StuckMailboxes1))}

NoStuckMailbox == (m_outbox /= <<>> \/ m_inbox /= <<>> => ENABLED (tick \/ poke \/ mSaid \/ m_receive)) /\ StuckMailboxes2 = {}

TypeOK ==
    /\ m \in [rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ echoed \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position \in DOMAIN m_outbox : IF DOMAIN m_outbox[position] = {"done"} THEN m_outbox[position].done = <<>> ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position2 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position2] = {"ring"} THEN m_inbox[position2].ring = <<>> ELSE FALSE)
====
