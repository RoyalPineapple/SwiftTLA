---- MODULE Desk ----
EXTENDS Integers, Sequences

VARIABLES bell, log, bell_inbox

vars == <<bell, log, bell_inbox>>

Init ==
    /\ bell = [rings |-> 0]
    /\ log = <<>>
    /\ bell_inbox = <<>>

press(loud) ==
    /\ Len(bell_inbox) = 0 \/ Len(bell_inbox) + 1 <= 1
    /\ Len(log) < 2
    /\ IF loud = 1 THEN log' = Append(log, loud) /\ bell_inbox' = Append(bell_inbox, [ring |-> <<>>]) /\ UNCHANGED bell ELSE log' = Append(log, loud) /\ UNCHANGED <<bell, bell_inbox>>

bell_receive ==
    /\ Len(bell_inbox) > 0
    /\ LET message == bell_inbox[0 + 1] IN bell' = [bell EXCEPT !.rings = bell.rings + 1] /\ bell_inbox' = Tail(bell_inbox) /\ UNCHANGED log

bell_receive_defined == Len(bell_inbox) > 0 => 0 \in 0..Len(bell_inbox) - 1 /\ (LET message == bell_inbox[0 + 1] IN bell_inbox /= <<>>)

Next ==
    \/ \E loud \in 0..1 : press(loud)
    \/ bell_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(bell_receive)

NoQueueOverfill == Len(bell_inbox) <= 1

bell_inbox_takes ==
    /\ Len(bell_inbox) > 0
    /\ LET message == bell_inbox[0 + 1] IN bell' = [bell EXCEPT !.rings = bell.rings + 1] /\ bell_inbox' = Tail(bell_inbox) /\ UNCHANGED log

NoUnacceptedMessage == bell_inbox = <<>> \/ ENABLED bell_inbox_takes

NoStuckMailbox == bell_inbox /= <<>> => ENABLED ((\E loud \in 0..1 : press(loud)) \/ bell_receive)

TypeOK ==
    /\ bell \in [rings: Int]
    /\ log \in Seq(Int)
    /\ DOMAIN bell_inbox = 1..Len(bell_inbox) /\ (\A position \in DOMAIN bell_inbox : IF DOMAIN bell_inbox[position] = {"ring"} THEN bell_inbox[position].ring = <<>> ELSE FALSE)
====
