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

poke == LET p_before == p.m_outbox IN LET p_before2 == p.m_inbox IN (Len(p_before) = 0 \/ (Len([p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])].m_outbox) <= Len(p_before) \/ Len([p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])].m_outbox) <= 1)) /\ (Len(p_before2) = 0 \/ (Len([p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])].m_inbox) <= Len(p_before2) \/ Len([p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])].m_inbox) <= 1)) /\ p' = [p EXCEPT !.m_inbox = Append(p.m_inbox, [ring |-> <<>>])] /\ UNCHANGED t

p_memberSaid == LET p_before3 == p.m_outbox IN LET p_before4 == p.m_inbox IN Len(p.m_outbox) > 0 /\ (LET reply == p.m_outbox[0 + 1] IN LET __write == [p EXCEPT !.m_outbox = Tail(p.m_outbox)] IN LET output == reply IN (Len(p_before3) = 0 \/ (Len([__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])].m_outbox) <= Len(p_before3) \/ Len([__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])].m_outbox) <= 1)) /\ (Len(p_before4) = 0 \/ (Len([__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])].m_inbox) <= Len(p_before4) \/ Len([__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])].m_inbox) <= 1)) /\ p' = [__write EXCEPT !.m_inbox = Append(__write.m_inbox, [ring |-> <<>>])] /\ UNCHANGED t)

p_memberSaid_defined == LET p_before3 == p.m_outbox IN LET p_before4 == p.m_inbox IN Len(p.m_outbox) > 0 => 0 \in 0..Len(p.m_outbox) - 1 /\ (LET reply == p.m_outbox[0 + 1] IN p.m_outbox /= <<>>)

p_m_receive == LET p_before5 == p.m_outbox IN LET p_before6 == p.m_inbox IN Len(p.m_inbox) > 0 /\ (LET message == p.m_inbox[0 + 1] IN LET __write2 == [p EXCEPT !.m_inbox = Tail(p.m_inbox)] IN LET __write3 == [__write2 EXCEPT !.m = [__write2.m EXCEPT !.rung = TRUE]] IN (Len(p_before5) = 0 \/ (Len([__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])].m_outbox) <= Len(p_before5) \/ Len([__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])].m_outbox) <= 1)) /\ (Len(p_before6) = 0 \/ (Len([__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])].m_inbox) <= Len(p_before6) \/ Len([__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])].m_inbox) <= 1)) /\ p' = [__write3 EXCEPT !.m_outbox = Append(__write3.m_outbox, [done |-> <<>>])] /\ UNCHANGED t)

p_m_receive_defined == LET p_before5 == p.m_outbox IN LET p_before6 == p.m_inbox IN Len(p.m_inbox) > 0 => 0 \in 0..Len(p.m_inbox) - 1 /\ (LET message == p.m_inbox[0 + 1] IN p.m_inbox /= <<>>)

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

TypeOK ==
    /\ p.m \in [rung: BOOLEAN] /\ (DOMAIN p.m_outbox = 1..Len(p.m_outbox) /\ (\A position7 \in DOMAIN p.m_outbox : IF DOMAIN p.m_outbox[position7] = {"done"} THEN p.m_outbox[position7].done = <<>> ELSE FALSE)) /\ (DOMAIN p.m_inbox = 1..Len(p.m_inbox) /\ (\A position8 \in DOMAIN p.m_inbox : IF DOMAIN p.m_inbox[position8] = {"ring"} THEN p.m_inbox[position8].ring = <<>> ELSE FALSE))
    /\ t \in BOOLEAN
====
