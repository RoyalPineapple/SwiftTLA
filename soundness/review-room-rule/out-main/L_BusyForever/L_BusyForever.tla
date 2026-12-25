---- MODULE L_BusyForever ----
EXTENDS Integers, Sequences

VARIABLES m, heard, m_outbox, m_inbox

vars == <<m, heard, m_outbox, m_inbox>>

Init ==
    /\ m = [s |-> [b |-> FALSE, position |-> "spin"], rung |-> FALSE]
    /\ heard = FALSE
    /\ m_outbox = <<>>
    /\ m_inbox = <<>>

poke == LET m_inbox_before == m_inbox IN (Len(m_inbox_before) = 0 \/ (Len(Append(m_inbox, [ring |-> <<>>])) <= Len(m_inbox_before) \/ Len(Append(m_inbox, [ring |-> <<>>])) <= 1)) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, heard, m_outbox>>

memberSaid == LET m_outbox_before == m_outbox IN Len(m_outbox) > 0 /\ (LET reply == m_outbox[0 + 1] IN LET output == reply IN (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ heard' = TRUE /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, m_inbox>>)

memberSaid_defined == LET m_outbox_before == m_outbox IN Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>>)

m_receive == LET m_outbox_before2 == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_inbox) > 0 /\ (LET message == m_inbox[0 + 1] IN (Len(m_outbox_before2) = 0 \/ (Len(Append(m_outbox, [done |-> <<>>])) <= Len(m_outbox_before2) \/ Len(Append(m_outbox, [done |-> <<>>])) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(Tail(m_inbox)) <= Len(m_inbox_before2) \/ Len(Tail(m_inbox)) <= 1)) /\ m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED heard)

m_receive_defined == LET m_outbox_before2 == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>>)

m_s_spin ==
    /\ m.s.position = "spin"
    /\ LET __write == [m EXCEPT !.s = [m.s EXCEPT !.b = ~m.s.b]] IN m' = [__write EXCEPT !.s = [__write.s EXCEPT !.position = "spin"]] /\ UNCHANGED <<heard, m_outbox, m_inbox>>

Terminating ==
    /\ m.s.position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ poke
    \/ memberSaid
    \/ m_receive
    \/ m_s_spin
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(memberSaid) /\ WF_vars(m_receive) /\ WF_vars(m_s_spin)

NoQueueOverfill == Len(m_outbox) <= 1 /\ Len(m_inbox) <= 1

m_outbox_takes ==
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN LET output == reply IN heard' = TRUE /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, m_inbox>>

m_inbox_takes ==
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED heard

NoUnacceptedMessage ==
    /\ m_outbox = <<>> \/ ENABLED m_outbox_takes
    /\ m_inbox = <<>> \/ ENABLED m_inbox_takes

TypeOK ==
    /\ m \in [s: [b: BOOLEAN, position: {"spin", "Done"}], rung: BOOLEAN]
    /\ heard \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position2 \in DOMAIN m_outbox : IF DOMAIN m_outbox[position2] = {"done"} THEN m_outbox[position2].done = <<>> ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position3 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position3] = {"ring"} THEN m_inbox[position3].ring = <<>> ELSE FALSE)
====
