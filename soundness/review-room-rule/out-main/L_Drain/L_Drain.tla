---- MODULE L_Drain ----
EXTENDS Integers, Sequences

VARIABLES a, b, t, heard, a_outbox, b_outbox, a_inbox, b_inbox

vars == <<a, b, t, heard, a_outbox, b_outbox, a_inbox, b_inbox>>

Init ==
    /\ a = [rung |-> FALSE]
    /\ b = [rung |-> FALSE]
    /\ t = FALSE
    /\ heard = FALSE
    /\ a_outbox = <<>>
    /\ b_outbox = <<>>
    /\ a_inbox = <<>>
    /\ b_inbox = <<>>

tick ==
    /\ t' = (~t)
    /\ UNCHANGED <<a, b, heard, a_outbox, b_outbox, a_inbox, b_inbox>>

pokeA == LET a_inbox_before == a_inbox IN (Len(a_inbox_before) = 0 \/ (Len(Append(a_inbox, [ring |-> <<>>])) <= Len(a_inbox_before) \/ Len(Append(a_inbox, [ring |-> <<>>])) <= 1)) /\ a_inbox' = Append(a_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, t, heard, a_outbox, b_outbox, b_inbox>>

pokeB == LET b_inbox_before == b_inbox IN (Len(b_inbox_before) = 0 \/ (Len(Append(b_inbox, [ring |-> <<>>])) <= Len(b_inbox_before) \/ Len(Append(b_inbox, [ring |-> <<>>])) <= 1)) /\ b_inbox' = Append(b_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, t, heard, a_outbox, b_outbox, a_inbox>>

aSaid == LET a_outbox_before == a_outbox IN LET b_inbox_before2 == b_inbox IN Len(a_outbox) > 0 /\ (LET reply == a_outbox[0 + 1] IN LET output == reply IN (Len(a_outbox_before) = 0 \/ (Len(Tail(a_outbox)) <= Len(a_outbox_before) \/ Len(Tail(a_outbox)) <= 1)) /\ (Len(b_inbox_before2) = 0 \/ (Len(Append(b_inbox, [ring |-> <<>>])) <= Len(b_inbox_before2) \/ Len(Append(b_inbox, [ring |-> <<>>])) <= 1)) /\ a_outbox' = Tail(a_outbox) /\ b_inbox' = Append(b_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, t, heard, b_outbox, a_inbox>>)

aSaid_defined == LET a_outbox_before == a_outbox IN LET b_inbox_before2 == b_inbox IN Len(a_outbox) > 0 => 0 \in 0..Len(a_outbox) - 1 /\ (LET reply == a_outbox[0 + 1] IN a_outbox /= <<>>)

bSaid == LET b_outbox_before == b_outbox IN Len(b_outbox) > 0 /\ (LET reply2 == b_outbox[0 + 1] IN LET output2 == reply2 IN (Len(b_outbox_before) = 0 \/ (Len(Tail(b_outbox)) <= Len(b_outbox_before) \/ Len(Tail(b_outbox)) <= 1)) /\ heard' = TRUE /\ b_outbox' = Tail(b_outbox) /\ UNCHANGED <<a, b, t, a_outbox, a_inbox, b_inbox>>)

bSaid_defined == LET b_outbox_before == b_outbox IN Len(b_outbox) > 0 => 0 \in 0..Len(b_outbox) - 1 /\ (LET reply2 == b_outbox[0 + 1] IN b_outbox /= <<>>)

a_receive == LET a_outbox_before2 == a_outbox IN LET a_inbox_before2 == a_inbox IN Len(a_inbox) > 0 /\ (LET message == a_inbox[0 + 1] IN (Len(a_outbox_before2) = 0 \/ (Len(Append(a_outbox, [done |-> <<>>])) <= Len(a_outbox_before2) \/ Len(Append(a_outbox, [done |-> <<>>])) <= 1)) /\ (Len(a_inbox_before2) = 0 \/ (Len(Tail(a_inbox)) <= Len(a_inbox_before2) \/ Len(Tail(a_inbox)) <= 1)) /\ a' = [a EXCEPT !.rung = TRUE] /\ a_outbox' = Append(a_outbox, [done |-> <<>>]) /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, t, heard, b_outbox, b_inbox>>)

a_receive_defined == LET a_outbox_before2 == a_outbox IN LET a_inbox_before2 == a_inbox IN Len(a_inbox) > 0 => 0 \in 0..Len(a_inbox) - 1 /\ (LET message == a_inbox[0 + 1] IN a_inbox /= <<>>)

b_receive == LET b_outbox_before2 == b_outbox IN LET b_inbox_before3 == b_inbox IN Len(b_inbox) > 0 /\ (LET message2 == b_inbox[0 + 1] IN (Len(b_outbox_before2) = 0 \/ (Len(Append(b_outbox, [done |-> <<>>])) <= Len(b_outbox_before2) \/ Len(Append(b_outbox, [done |-> <<>>])) <= 1)) /\ (Len(b_inbox_before3) = 0 \/ (Len(Tail(b_inbox)) <= Len(b_inbox_before3) \/ Len(Tail(b_inbox)) <= 1)) /\ b' = [b EXCEPT !.rung = TRUE] /\ b_outbox' = Append(b_outbox, [done |-> <<>>]) /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, t, heard, a_outbox, a_inbox>>)

b_receive_defined == LET b_outbox_before2 == b_outbox IN LET b_inbox_before3 == b_inbox IN Len(b_inbox) > 0 => 0 \in 0..Len(b_inbox) - 1 /\ (LET message2 == b_inbox[0 + 1] IN b_inbox /= <<>>)

Next ==
    \/ tick
    \/ pokeA
    \/ pokeB
    \/ aSaid
    \/ bSaid
    \/ a_receive
    \/ b_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(aSaid) /\ WF_vars(bSaid) /\ WF_vars(a_receive) /\ WF_vars(b_receive)

NoQueueOverfill == Len(a_outbox) <= 1 /\ Len(b_outbox) <= 1 /\ Len(a_inbox) <= 1 /\ Len(b_inbox) <= 1

a_outbox_takes ==
    /\ Len(a_outbox) > 0
    /\ LET reply == a_outbox[0 + 1] IN LET output == reply IN a_outbox' = Tail(a_outbox) /\ b_inbox' = Append(b_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, t, heard, b_outbox, a_inbox>>

b_outbox_takes ==
    /\ Len(b_outbox) > 0
    /\ LET reply2 == b_outbox[0 + 1] IN LET output2 == reply2 IN heard' = TRUE /\ b_outbox' = Tail(b_outbox) /\ UNCHANGED <<a, b, t, a_outbox, a_inbox, b_inbox>>

a_inbox_takes ==
    /\ Len(a_inbox) > 0
    /\ LET message == a_inbox[0 + 1] IN a' = [a EXCEPT !.rung = TRUE] /\ a_outbox' = Append(a_outbox, [done |-> <<>>]) /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, t, heard, b_outbox, b_inbox>>

b_inbox_takes ==
    /\ Len(b_inbox) > 0
    /\ LET message2 == b_inbox[0 + 1] IN b' = [b EXCEPT !.rung = TRUE] /\ b_outbox' = Append(b_outbox, [done |-> <<>>]) /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, t, heard, a_outbox, a_inbox>>

NoUnacceptedMessage ==
    /\ a_outbox = <<>> \/ ENABLED a_outbox_takes
    /\ b_outbox = <<>> \/ ENABLED b_outbox_takes
    /\ a_inbox = <<>> \/ ENABLED a_inbox_takes
    /\ b_inbox = <<>> \/ ENABLED b_inbox_takes

TypeOK ==
    /\ a \in [rung: BOOLEAN]
    /\ b \in [rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ heard \in BOOLEAN
    /\ DOMAIN a_outbox = 1..Len(a_outbox) /\ (\A position \in DOMAIN a_outbox : IF DOMAIN a_outbox[position] = {"done"} THEN a_outbox[position].done = <<>> ELSE FALSE)
    /\ DOMAIN b_outbox = 1..Len(b_outbox) /\ (\A position2 \in DOMAIN b_outbox : IF DOMAIN b_outbox[position2] = {"done"} THEN b_outbox[position2].done = <<>> ELSE FALSE)
    /\ DOMAIN a_inbox = 1..Len(a_inbox) /\ (\A position3 \in DOMAIN a_inbox : IF DOMAIN a_inbox[position3] = {"ring"} THEN a_inbox[position3].ring = <<>> ELSE FALSE)
    /\ DOMAIN b_inbox = 1..Len(b_inbox) /\ (\A position4 \in DOMAIN b_inbox : IF DOMAIN b_inbox[position4] = {"ring"} THEN b_inbox[position4].ring = <<>> ELSE FALSE)
====
