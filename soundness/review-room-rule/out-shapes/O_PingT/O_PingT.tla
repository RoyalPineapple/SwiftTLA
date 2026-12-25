---- MODULE O_PingT ----
EXTENDS Integers, Sequences

VARIABLES p, t

vars == <<p, t>>

Init ==
    /\ p = [m |-> [rung |-> FALSE], m_outbox |-> <<>>, m_inbox |-> <<>>]
    /\ t = FALSE

tick ==
    /\ t' = (~t)
    /\ UNCHANGED p

poke ==
    /\ Len(p.m_inbox) = 0 \/ Len(p.m_inbox) + 1 <= 1
    /\ p' = [p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])]
    /\ UNCHANGED t

p_memberSaid ==
    /\ Len(p.m_inbox) = 0 \/ Len(p.m_inbox) + 1 <= 1
    /\ Len(p.m_outbox) > 0
    /\ LET reply == p.m_outbox[0 + 1] IN LET __write == [p EXCEPT !.m_outbox = Tail(p.m_outbox)] IN LET output == reply IN p' = [__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])] /\ UNCHANGED t

p_memberSaid_defined == Len(p.m_inbox) = 0 \/ Len(p.m_inbox) + 1 <= 1 => (Len(p.m_outbox) > 0 => 0 \in 0..Len(p.m_outbox) - 1 /\ (LET reply == p.m_outbox[0 + 1] IN p.m_outbox /= <<>>))

p_m_receive ==
    /\ Len(p.m_outbox) = 0 \/ Len(p.m_outbox) + 1 <= 1
    /\ Len(p.m_inbox) > 0
    /\ LET message == p.m_inbox[0 + 1] IN LET __write2 == [p EXCEPT !.m_inbox = Tail(p.m_inbox)] IN LET __write3 == [__write2 EXCEPT !.m = [__write2.m EXCEPT !.rung = TRUE]] IN p' = [__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])] /\ UNCHANGED t

p_m_receive_defined == Len(p.m_outbox) = 0 \/ Len(p.m_outbox) + 1 <= 1 => (Len(p.m_inbox) > 0 => 0 \in 0..Len(p.m_inbox) - 1 /\ (LET message == p.m_inbox[0 + 1] IN p.m_inbox /= <<>>))

Next ==
    \/ tick
    \/ poke
    \/ p_memberSaid
    \/ p_m_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(p_memberSaid) /\ WF_vars(p_m_receive)

p_NoQueueOverfill == Len(p.m_outbox) <= 1 /\ Len(p.m_inbox) <= 1

p_m_outbox_takes ==
    /\ Len(p.m_outbox) > 0
    /\ LET reply == p.m_outbox[0 + 1] IN LET __write4 == [p EXCEPT !.m_outbox = Tail(p.m_outbox)] IN LET output == reply IN p' = [__write4 EXCEPT !.m_inbox = Append(__write4.m_inbox, [ring |-> <<>>])] /\ UNCHANGED t

p_m_inbox_takes ==
    /\ Len(p.m_inbox) > 0
    /\ LET message == p.m_inbox[0 + 1] IN LET __write5 == [p EXCEPT !.m_inbox = Tail(p.m_inbox)] IN LET __write6 == [__write5 EXCEPT !.m = [__write5.m EXCEPT !.rung = TRUE]] IN p' = [__write6 EXCEPT !.m_outbox = Append(__write6.m_outbox, [done |-> <<>>])] /\ UNCHANGED t

NoUnacceptedMessage ==
    /\ p.m_outbox = <<>> \/ ENABLED p_m_outbox_takes
    /\ p.m_inbox = <<>> \/ ENABLED p_m_inbox_takes

NoStuckMailbox == p.m_outbox /= <<>> \/ p.m_inbox /= <<>> => ENABLED (tick \/ poke \/ p_memberSaid \/ p_m_receive)

TypeOK ==
    /\ p.m \in [rung: BOOLEAN] /\ (DOMAIN p.m_outbox = 1..Len(p.m_outbox) /\ (\A position7 \in DOMAIN p.m_outbox : IF DOMAIN p.m_outbox[position7] = {"done"} THEN p.m_outbox[position7].done = <<>> ELSE FALSE)) /\ (DOMAIN p.m_inbox = 1..Len(p.m_inbox) /\ (\A position8 \in DOMAIN p.m_inbox : IF DOMAIN p.m_inbox[position8] = {"ring"} THEN p.m_inbox[position8].ring = <<>> ELSE FALSE))
    /\ t \in BOOLEAN
====
