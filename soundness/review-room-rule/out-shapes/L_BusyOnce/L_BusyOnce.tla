---- MODULE L_BusyOnce ----
EXTENDS Integers, Sequences

VARIABLES m, t, m_outbox, m_inbox

vars == <<m, t, m_outbox, m_inbox>>

Init ==
    /\ m = [w |-> [ran |-> FALSE, position |-> "go"], rung |-> FALSE]
    /\ t = FALSE
    /\ m_outbox = <<>>
    /\ m_inbox = <<>>

tick ==
    /\ t' = (~t)
    /\ UNCHANGED <<m, m_outbox, m_inbox>>

poke ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ m_inbox' = Append(m_inbox, [ring |-> <<>>])
    /\ UNCHANGED <<m, t, m_outbox>>

memberSaid ==
    /\ Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>>

memberSaid_defined == Len(m_inbox) = 0 \/ Len(m_inbox) + 1 <= 1 => (Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>>))

m_receive ==
    /\ Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED t

m_receive_defined == Len(m_outbox) = 0 \/ Len(m_outbox) + 1 <= 1 => (Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>>))

m_w_go ==
    /\ m.w.position = "go"
    /\ LET __write == [m EXCEPT !.w = [m.w EXCEPT !.ran = TRUE]] IN m' = [__write EXCEPT !.w = [__write.w EXCEPT !.position = "Done"]] /\ UNCHANGED <<t, m_outbox, m_inbox>>

Terminating ==
    /\ m.w.position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ tick
    \/ poke
    \/ memberSaid
    \/ m_receive
    \/ m_w_go
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(memberSaid) /\ WF_vars(m_receive) /\ WF_vars(m_w_go)

NoQueueOverfill == Len(m_outbox) <= 1 /\ Len(m_inbox) <= 1

m_outbox_takes ==
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t>>

m_inbox_takes ==
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED t

NoUnacceptedMessage ==
    /\ m_outbox = <<>> \/ ENABLED m_outbox_takes
    /\ m_inbox = <<>> \/ ENABLED m_inbox_takes

NoStuckMailbox == m_outbox /= <<>> \/ m_inbox /= <<>> => ENABLED (tick \/ poke \/ memberSaid \/ m_receive \/ m_w_go)

TypeOK ==
    /\ m \in [w: [ran: BOOLEAN, position: {"go", "Done"}], rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position2 \in DOMAIN m_outbox : IF DOMAIN m_outbox[position2] = {"done"} THEN m_outbox[position2].done = <<>> ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position3 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position3] = {"ring"} THEN m_inbox[position3].ring = <<>> ELSE FALSE)
====
