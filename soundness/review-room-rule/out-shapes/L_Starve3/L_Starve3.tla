---- MODULE L_Starve3 ----
EXTENDS Integers, Sequences

VARIABLES a, b, c, rings, a_outbox, b_outbox, c_outbox, a_inbox, b_inbox, c_inbox

vars == <<a, b, c, rings, a_outbox, b_outbox, c_outbox, a_inbox, b_inbox, c_inbox>>

Init ==
    /\ a = [rung |-> FALSE, tapped |-> FALSE]
    /\ b = [rung |-> FALSE, tapped |-> FALSE]
    /\ c = [rung |-> FALSE]
    /\ rings = 0
    /\ a_outbox = <<>>
    /\ b_outbox = <<>>
    /\ c_outbox = <<>>
    /\ a_inbox = <<>>
    /\ b_inbox = <<>>
    /\ c_inbox = <<>>

pokeA ==
    /\ Len(a_inbox) = 0 \/ Len(a_inbox) + 1 <= 1
    /\ rings < 3
    /\ rings' = rings + 1
    /\ a_inbox' = Append(a_inbox, [ring |-> <<>>])
    /\ UNCHANGED <<a, b, c, a_outbox, b_outbox, c_outbox, b_inbox, c_inbox>>

pokeC ==
    /\ Len(c_inbox) = 0 \/ Len(c_inbox) + 1 <= 1
    /\ c_inbox' = Append(c_inbox, [ring |-> <<>>])
    /\ UNCHANGED <<a, b, c, rings, a_outbox, b_outbox, c_outbox, a_inbox, b_inbox>>

aSaid ==
    /\ Len(b_inbox) = 0 \/ Len(b_inbox) + 1 <= 1
    /\ Len(a_outbox) > 0
    /\ LET reply == a_outbox[0 + 1] IN LET output == reply IN a_outbox' = Tail(a_outbox) /\ b_inbox' = Append(b_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, b_outbox, c_outbox, a_inbox, c_inbox>>

aSaid_defined == Len(b_inbox) = 0 \/ Len(b_inbox) + 1 <= 1 => (Len(a_outbox) > 0 => 0 \in 0..Len(a_outbox) - 1 /\ (LET reply == a_outbox[0 + 1] IN a_outbox /= <<>>))

bSaid ==
    /\ Len(a_inbox) = 0 \/ Len(a_inbox) + 1 <= 1
    /\ Len(b_outbox) > 0
    /\ LET reply2 == b_outbox[0 + 1] IN LET output2 == reply2 IN b_outbox' = Tail(b_outbox) /\ a_inbox' = Append(a_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, a_outbox, c_outbox, b_inbox, c_inbox>>

bSaid_defined == Len(a_inbox) = 0 \/ Len(a_inbox) + 1 <= 1 => (Len(b_outbox) > 0 => 0 \in 0..Len(b_outbox) - 1 /\ (LET reply2 == b_outbox[0 + 1] IN b_outbox /= <<>>))

cSaid ==
    /\ Len(a_inbox) = 0 \/ Len(a_inbox) + 1 <= 1
    /\ Len(b_inbox) = 0 \/ Len(b_inbox) + 1 <= 1
    /\ Len(c_outbox) > 0
    /\ LET reply3 == c_outbox[0 + 1] IN LET output3 == reply3 IN c_outbox' = Tail(c_outbox) /\ a_inbox' = Append(a_inbox, [tap |-> <<>>]) /\ b_inbox' = Append(b_inbox, [tap |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, a_outbox, b_outbox, c_inbox>>

cSaid_defined == Len(a_inbox) = 0 \/ Len(a_inbox) + 1 <= 1 => (Len(b_inbox) = 0 \/ Len(b_inbox) + 1 <= 1 => (Len(c_outbox) > 0 => 0 \in 0..Len(c_outbox) - 1 /\ (LET reply3 == c_outbox[0 + 1] IN c_outbox /= <<>>)))

a_receive ==
    /\ Len(a_outbox) = 0 \/ Len(a_outbox) + 1 <= 1
    /\ Len(a_inbox) > 0
    /\ LET message == a_inbox[0 + 1] IN IF DOMAIN message = {"ring"} THEN a' = [a EXCEPT !.rung = TRUE] /\ a_outbox' = Append(a_outbox, [done |-> <<>>]) /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, c, rings, b_outbox, c_outbox, b_inbox, c_inbox>> ELSE a' = [a EXCEPT !.tapped = TRUE] /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, c, rings, a_outbox, b_outbox, c_outbox, b_inbox, c_inbox>>

a_receive_defined == Len(a_outbox) = 0 \/ Len(a_outbox) + 1 <= 1 => (Len(a_inbox) > 0 => 0 \in 0..Len(a_inbox) - 1 /\ (LET message == a_inbox[0 + 1] IN a_inbox /= <<>>))

b_receive ==
    /\ Len(b_outbox) = 0 \/ Len(b_outbox) + 1 <= 1
    /\ Len(b_inbox) > 0
    /\ LET message2 == b_inbox[0 + 1] IN IF DOMAIN message2 = {"ring"} THEN b' = [b EXCEPT !.rung = TRUE] /\ b_outbox' = Append(b_outbox, [done |-> <<>>]) /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, c, rings, a_outbox, c_outbox, a_inbox, c_inbox>> ELSE b' = [b EXCEPT !.tapped = TRUE] /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, c, rings, a_outbox, b_outbox, c_outbox, a_inbox, c_inbox>>

b_receive_defined == Len(b_outbox) = 0 \/ Len(b_outbox) + 1 <= 1 => (Len(b_inbox) > 0 => 0 \in 0..Len(b_inbox) - 1 /\ (LET message2 == b_inbox[0 + 1] IN b_inbox /= <<>>))

c_receive ==
    /\ Len(c_outbox) = 0 \/ Len(c_outbox) + 1 <= 1
    /\ Len(c_inbox) > 0
    /\ LET message3 == c_inbox[0 + 1] IN c' = [c EXCEPT !.rung = TRUE] /\ c_outbox' = Append(c_outbox, [done |-> <<>>]) /\ c_inbox' = Tail(c_inbox) /\ UNCHANGED <<a, b, rings, a_outbox, b_outbox, a_inbox, b_inbox>>

c_receive_defined == Len(c_outbox) = 0 \/ Len(c_outbox) + 1 <= 1 => (Len(c_inbox) > 0 => 0 \in 0..Len(c_inbox) - 1 /\ (LET message3 == c_inbox[0 + 1] IN c_inbox /= <<>>))

Next ==
    \/ pokeA
    \/ pokeC
    \/ aSaid
    \/ bSaid
    \/ cSaid
    \/ a_receive
    \/ b_receive
    \/ c_receive

Spec == Init /\ [][Next]_vars /\ WF_vars(aSaid) /\ WF_vars(bSaid) /\ WF_vars(cSaid) /\ WF_vars(a_receive) /\ WF_vars(b_receive) /\ WF_vars(c_receive)

NoQueueOverfill == Len(a_outbox) <= 1 /\ Len(b_outbox) <= 1 /\ Len(c_outbox) <= 1 /\ Len(a_inbox) <= 1 /\ Len(b_inbox) <= 1 /\ Len(c_inbox) <= 1

a_outbox_takes ==
    /\ Len(a_outbox) > 0
    /\ LET reply == a_outbox[0 + 1] IN LET output == reply IN a_outbox' = Tail(a_outbox) /\ b_inbox' = Append(b_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, b_outbox, c_outbox, a_inbox, c_inbox>>

b_outbox_takes ==
    /\ Len(b_outbox) > 0
    /\ LET reply2 == b_outbox[0 + 1] IN LET output2 == reply2 IN b_outbox' = Tail(b_outbox) /\ a_inbox' = Append(a_inbox, [ring |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, a_outbox, c_outbox, b_inbox, c_inbox>>

c_outbox_takes ==
    /\ Len(c_outbox) > 0
    /\ LET reply3 == c_outbox[0 + 1] IN LET output3 == reply3 IN c_outbox' = Tail(c_outbox) /\ a_inbox' = Append(a_inbox, [tap |-> <<>>]) /\ b_inbox' = Append(b_inbox, [tap |-> <<>>]) /\ UNCHANGED <<a, b, c, rings, a_outbox, b_outbox, c_inbox>>

a_inbox_takes ==
    /\ Len(a_inbox) > 0
    /\ LET message == a_inbox[0 + 1] IN IF DOMAIN message = {"ring"} THEN a' = [a EXCEPT !.rung = TRUE] /\ a_outbox' = Append(a_outbox, [done |-> <<>>]) /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, c, rings, b_outbox, c_outbox, b_inbox, c_inbox>> ELSE a' = [a EXCEPT !.tapped = TRUE] /\ a_inbox' = Tail(a_inbox) /\ UNCHANGED <<b, c, rings, a_outbox, b_outbox, c_outbox, b_inbox, c_inbox>>

b_inbox_takes ==
    /\ Len(b_inbox) > 0
    /\ LET message2 == b_inbox[0 + 1] IN IF DOMAIN message2 = {"ring"} THEN b' = [b EXCEPT !.rung = TRUE] /\ b_outbox' = Append(b_outbox, [done |-> <<>>]) /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, c, rings, a_outbox, c_outbox, a_inbox, c_inbox>> ELSE b' = [b EXCEPT !.tapped = TRUE] /\ b_inbox' = Tail(b_inbox) /\ UNCHANGED <<a, c, rings, a_outbox, b_outbox, c_outbox, a_inbox, c_inbox>>

c_inbox_takes ==
    /\ Len(c_inbox) > 0
    /\ LET message3 == c_inbox[0 + 1] IN c' = [c EXCEPT !.rung = TRUE] /\ c_outbox' = Append(c_outbox, [done |-> <<>>]) /\ c_inbox' = Tail(c_inbox) /\ UNCHANGED <<a, b, rings, a_outbox, b_outbox, a_inbox, b_inbox>>

NoUnacceptedMessage ==
    /\ a_outbox = <<>> \/ ENABLED a_outbox_takes
    /\ b_outbox = <<>> \/ ENABLED b_outbox_takes
    /\ c_outbox = <<>> \/ ENABLED c_outbox_takes
    /\ a_inbox = <<>> \/ ENABLED a_inbox_takes
    /\ b_inbox = <<>> \/ ENABLED b_inbox_takes
    /\ c_inbox = <<>> \/ ENABLED c_inbox_takes

NoStuckMailbox == a_outbox /= <<>> \/ b_outbox /= <<>> \/ c_outbox /= <<>> \/ a_inbox /= <<>> \/ b_inbox /= <<>> \/ c_inbox /= <<>> => ENABLED (pokeA \/ pokeC \/ aSaid \/ bSaid \/ cSaid \/ a_receive \/ b_receive \/ c_receive)

TypeOK ==
    /\ a \in [rung: BOOLEAN, tapped: BOOLEAN]
    /\ b \in [rung: BOOLEAN, tapped: BOOLEAN]
    /\ c \in [rung: BOOLEAN]
    /\ rings \in Int
    /\ DOMAIN a_outbox = 1..Len(a_outbox) /\ (\A position \in DOMAIN a_outbox : IF DOMAIN a_outbox[position] = {"done"} THEN a_outbox[position].done = <<>> ELSE FALSE)
    /\ DOMAIN b_outbox = 1..Len(b_outbox) /\ (\A position2 \in DOMAIN b_outbox : IF DOMAIN b_outbox[position2] = {"done"} THEN b_outbox[position2].done = <<>> ELSE FALSE)
    /\ DOMAIN c_outbox = 1..Len(c_outbox) /\ (\A position3 \in DOMAIN c_outbox : IF DOMAIN c_outbox[position3] = {"done"} THEN c_outbox[position3].done = <<>> ELSE FALSE)
    /\ DOMAIN a_inbox = 1..Len(a_inbox) /\ (\A position4 \in DOMAIN a_inbox : IF DOMAIN a_inbox[position4] = {"ring"} THEN a_inbox[position4].ring = <<>> ELSE IF DOMAIN a_inbox[position4] = {"tap"} THEN a_inbox[position4].tap = <<>> ELSE FALSE)
    /\ DOMAIN b_inbox = 1..Len(b_inbox) /\ (\A position5 \in DOMAIN b_inbox : IF DOMAIN b_inbox[position5] = {"ring"} THEN b_inbox[position5].ring = <<>> ELSE IF DOMAIN b_inbox[position5] = {"tap"} THEN b_inbox[position5].tap = <<>> ELSE FALSE)
    /\ DOMAIN c_inbox = 1..Len(c_inbox) /\ (\A position6 \in DOMAIN c_inbox : IF DOMAIN c_inbox[position6] = {"ring"} THEN c_inbox[position6].ring = <<>> ELSE FALSE)
====
