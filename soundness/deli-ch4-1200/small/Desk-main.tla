---- MODULE Desk ----
EXTENDS Integers, Sequences

VARIABLES bell, log, bell_inbox

vars == <<bell, log, bell_inbox>>

Init ==
    /\ bell = [rings |-> 0]
    /\ log = <<>>
    /\ bell_inbox = <<>>

press(loud) == LET bell_inbox_before == bell_inbox IN Len(log) < 2 /\ (IF loud = 1 THEN (Len(bell_inbox_before) = 0 \/ (Len(Append(bell_inbox, [ring |-> <<>>])) <= Len(bell_inbox_before) \/ Len(Append(bell_inbox, [ring |-> <<>>])) <= 1)) /\ log' = Append(log, loud) /\ bell_inbox' = Append(bell_inbox, [ring |-> <<>>]) /\ UNCHANGED bell ELSE (Len(bell_inbox_before) = 0 \/ (Len(bell_inbox) <= Len(bell_inbox_before) \/ Len(bell_inbox) <= 1)) /\ log' = Append(log, loud) /\ UNCHANGED <<bell, bell_inbox>>)

bell_receive == LET bell_inbox_before2 == bell_inbox IN Len(bell_inbox) > 0 /\ (LET message == bell_inbox[0 + 1] IN (Len(bell_inbox_before2) = 0 \/ (Len(Tail(bell_inbox)) <= Len(bell_inbox_before2) \/ Len(Tail(bell_inbox)) <= 1)) /\ bell' = [bell EXCEPT !.rings = bell.rings + 1] /\ bell_inbox' = Tail(bell_inbox) /\ UNCHANGED log)

bell_receive_defined == LET bell_inbox_before2 == bell_inbox IN Len(bell_inbox) > 0 => 0 \in 0..Len(bell_inbox) - 1 /\ (LET message == bell_inbox[0 + 1] IN bell_inbox /= <<>>)

Next ==
    \/ \E loud \in 0..1 : press(loud)
    \/ bell_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(bell_receive)

NoQueueOverfill == Len(bell_inbox) <= 1

bell_inbox_takes ==
    /\ Len(bell_inbox) > 0
    /\ LET message == bell_inbox[0 + 1] IN bell' = [bell EXCEPT !.rings = bell.rings + 1] /\ bell_inbox' = Tail(bell_inbox) /\ UNCHANGED log

NoUnacceptedMessage == bell_inbox = <<>> \/ ENABLED bell_inbox_takes

TypeOK ==
    /\ bell \in [rings: Int]
    /\ log \in Seq(Int)
    /\ DOMAIN bell_inbox = 1..Len(bell_inbox) /\ (\A position \in DOMAIN bell_inbox : IF DOMAIN bell_inbox[position] = {"ring"} THEN bell_inbox[position].ring = <<>> ELSE FALSE)
====
