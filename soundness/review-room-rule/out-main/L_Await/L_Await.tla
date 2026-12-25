---- MODULE L_Await ----
EXTENDS Integers, Sequences

CONSTANT None

VARIABLES m, t, got, m_outbox, m_inbox, position, processCallValue_0, process_waiting

vars == <<m, t, got, m_outbox, m_inbox, position, processCallValue_0, process_waiting>>

Init ==
    /\ m = [rung |-> FALSE]
    /\ t = FALSE
    /\ got = FALSE
    /\ m_outbox = <<>>
    /\ m_inbox = <<>>
    /\ position = "askOfM"
    /\ processCallValue_0 = None
    /\ process_waiting = FALSE

tick ==
    /\ t' = (~t)
    /\ UNCHANGED <<m, got, m_outbox, m_inbox, position, processCallValue_0, process_waiting>>

poke == LET m_inbox_before == m_inbox IN (Len(m_inbox_before) = 0 \/ (Len(Append(m_inbox, [ring |-> <<>>])) <= Len(m_inbox_before) \/ Len(Append(m_inbox, [ring |-> <<>>])) <= 1)) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t, got, m_outbox, position, processCallValue_0, process_waiting>>

memberSaid == LET m_outbox_before == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_outbox) > 0 /\ (LET reply == m_outbox[0 + 1] IN IF DOMAIN reply = {"_return_ask"} THEN IF IF DOMAIN reply._return_ask._caller = {"caller0"} THEN reply._return_ask._caller.caller0.site = 0 ELSE FALSE THEN IF reply._return_ask._caller.caller0.retired THEN (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(m_inbox) <= Len(m_inbox_before2) \/ Len(m_inbox) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>> ELSE (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(m_inbox) <= Len(m_inbox_before2) \/ Len(m_inbox) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ position' = "afterAskOfM" /\ processCallValue_0' = reply._return_ask.result /\ process_waiting' = FALSE /\ UNCHANGED <<m, t, got, m_inbox>> ELSE (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(m_inbox) <= Len(m_inbox_before2) \/ Len(m_inbox) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>> ELSE IF DOMAIN reply = {"done"} THEN LET output == [done |-> <<>>] IN (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(Append(m_inbox, [ring |-> <<>>])) <= Len(m_inbox_before2) \/ Len(Append(m_inbox, [ring |-> <<>>])) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t, got, position, processCallValue_0, process_waiting>> ELSE (Len(m_outbox_before) = 0 \/ (Len(Tail(m_outbox)) <= Len(m_outbox_before) \/ Len(Tail(m_outbox)) <= 1)) /\ (Len(m_inbox_before2) = 0 \/ (Len(m_inbox) <= Len(m_inbox_before2) \/ Len(m_inbox) <= 1)) /\ m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>>)

memberSaid_defined == LET m_outbox_before == m_outbox IN LET m_inbox_before2 == m_inbox IN Len(m_outbox) > 0 => 0 \in 0..Len(m_outbox) - 1 /\ (LET reply == m_outbox[0 + 1] IN m_outbox /= <<>> /\ (IF DOMAIN reply = {"_return_ask"} THEN DOMAIN reply = {"_return_ask"} /\ (DOMAIN reply._return_ask._caller = {"caller0"} => DOMAIN reply = {"_return_ask"} /\ DOMAIN reply._return_ask._caller = {"caller0"}) /\ (IF IF DOMAIN reply._return_ask._caller = {"caller0"} THEN reply._return_ask._caller.caller0.site = 0 ELSE FALSE THEN DOMAIN reply = {"_return_ask"} /\ DOMAIN reply._return_ask._caller = {"caller0"} /\ (reply._return_ask._caller.caller0.retired \/ (process_waiting /\ (process_waiting => position = "askOfM" /\ (position = "askOfM" => DOMAIN reply = {"_return_ask"})))) ELSE FALSE) ELSE DOMAIN reply = {"done"} \/ FALSE))

m_receive == LET m_outbox_before2 == m_outbox IN LET m_inbox_before3 == m_inbox IN Len(m_inbox) > 0 /\ (LET message == m_inbox[0 + 1] IN IF DOMAIN message = {"ring"} THEN (Len(m_outbox_before2) = 0 \/ (Len(Append(m_outbox, [done |-> <<>>])) <= Len(m_outbox_before2) \/ Len(Append(m_outbox, [done |-> <<>>])) <= 1)) /\ (Len(m_inbox_before3) = 0 \/ (Len(Tail(m_inbox)) <= Len(m_inbox_before3) \/ Len(Tail(m_inbox)) <= 1)) /\ m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, got, position, processCallValue_0, process_waiting>> ELSE (Len(m_outbox_before2) = 0 \/ (Len(Append(m_outbox, [_return_ask |-> [result |-> TRUE, _caller |-> message.ask._caller]])) <= Len(m_outbox_before2) \/ Len(Append(m_outbox, [_return_ask |-> [result |-> TRUE, _caller |-> message.ask._caller]])) <= 1)) /\ (Len(m_inbox_before3) = 0 \/ (Len(Tail(m_inbox)) <= Len(m_inbox_before3) \/ Len(Tail(m_inbox)) <= 1)) /\ m_outbox' = Append(m_outbox, [_return_ask |-> [result |-> TRUE, _caller |-> message.ask._caller]]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<m, t, got, position, processCallValue_0, process_waiting>>)

m_receive_defined == LET m_outbox_before2 == m_outbox IN LET m_inbox_before3 == m_inbox IN Len(m_inbox) > 0 => 0 \in 0..Len(m_inbox) - 1 /\ (LET message == m_inbox[0 + 1] IN m_inbox /= <<>> /\ (DOMAIN message = {"ring"} \/ DOMAIN message = {"ask"}))

askOfM == LET m_inbox_before4 == m_inbox IN position = "askOfM" /\ ~process_waiting /\ (Len(m_inbox_before4) = 0 \/ (Len(Append(m_inbox, [ask |-> [_caller |-> [caller0 |-> [site |-> 0, retired |-> FALSE]]]])) <= Len(m_inbox_before4) \/ Len(Append(m_inbox, [ask |-> [_caller |-> [caller0 |-> [site |-> 0, retired |-> FALSE]]]])) <= 1)) /\ m_inbox' = Append(m_inbox, [ask |-> [_caller |-> [caller0 |-> [site |-> 0, retired |-> FALSE]]]]) /\ process_waiting' = TRUE /\ UNCHANGED <<m, t, got, m_outbox, position, processCallValue_0>>

afterAskOfM ==
    /\ position = "afterAskOfM"
    /\ LET processCallValue_03 == processCallValue_0 IN LET processCallValue_02 == processCallValue_03 IN got' = processCallValue_02 /\ position' = "Done" /\ UNCHANGED <<m, t, m_outbox, m_inbox, processCallValue_0, process_waiting>>

afterAskOfM_defined == position = "afterAskOfM" => processCallValue_0 /= None

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ tick
    \/ poke
    \/ memberSaid
    \/ m_receive
    \/ askOfM
    \/ afterAskOfM
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(memberSaid) /\ WF_vars(m_receive) /\ WF_vars(askOfM \/ afterAskOfM)

NoQueueOverfill == Len(m_outbox) <= 1 /\ Len(m_inbox) <= 1

m_outbox_takes ==
    /\ Len(m_outbox) > 0
    /\ LET reply == m_outbox[0 + 1] IN IF DOMAIN reply = {"_return_ask"} THEN IF IF DOMAIN reply._return_ask._caller = {"caller0"} THEN reply._return_ask._caller.caller0.site = 0 ELSE FALSE THEN IF reply._return_ask._caller.caller0.retired THEN m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>> ELSE m_outbox' = Tail(m_outbox) /\ position' = "afterAskOfM" /\ processCallValue_0' = reply._return_ask.result /\ process_waiting' = FALSE /\ UNCHANGED <<m, t, got, m_inbox>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>> ELSE IF DOMAIN reply = {"done"} THEN LET output == [done |-> <<>>] IN m_outbox' = Tail(m_outbox) /\ m_inbox' = Append(m_inbox, [ring |-> <<>>]) /\ UNCHANGED <<m, t, got, position, processCallValue_0, process_waiting>> ELSE m_outbox' = Tail(m_outbox) /\ UNCHANGED <<m, t, got, m_inbox, position, processCallValue_0, process_waiting>>

m_inbox_takes ==
    /\ Len(m_inbox) > 0
    /\ LET message == m_inbox[0 + 1] IN IF DOMAIN message = {"ring"} THEN m' = [m EXCEPT !.rung = TRUE] /\ m_outbox' = Append(m_outbox, [done |-> <<>>]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<t, got, position, processCallValue_0, process_waiting>> ELSE m_outbox' = Append(m_outbox, [_return_ask |-> [result |-> TRUE, _caller |-> message.ask._caller]]) /\ m_inbox' = Tail(m_inbox) /\ UNCHANGED <<m, t, got, position, processCallValue_0, process_waiting>>

NoUnacceptedMessage ==
    /\ m_outbox = <<>> \/ ENABLED m_outbox_takes
    /\ m_inbox = <<>> \/ ENABLED m_inbox_takes

TypeOK ==
    /\ m \in [rung: BOOLEAN]
    /\ t \in BOOLEAN
    /\ got \in BOOLEAN
    /\ DOMAIN m_outbox = 1..Len(m_outbox) /\ (\A position2 \in DOMAIN m_outbox : IF DOMAIN m_outbox[position2] = {"done"} THEN m_outbox[position2].done = <<>> ELSE IF DOMAIN m_outbox[position2] = {"_return_ask"} THEN m_outbox[position2]._return_ask.result \in BOOLEAN /\ (IF DOMAIN m_outbox[position2]._return_ask._caller = {"caller0"} THEN m_outbox[position2]._return_ask._caller.caller0 \in [site: Int, retired: BOOLEAN] ELSE FALSE) ELSE FALSE)
    /\ DOMAIN m_inbox = 1..Len(m_inbox) /\ (\A position3 \in DOMAIN m_inbox : IF DOMAIN m_inbox[position3] = {"ring"} THEN m_inbox[position3].ring = <<>> ELSE IF DOMAIN m_inbox[position3] = {"ask"} THEN IF DOMAIN m_inbox[position3].ask._caller = {"caller0"} THEN m_inbox[position3].ask._caller.caller0 \in [site: Int, retired: BOOLEAN] ELSE FALSE ELSE FALSE)
    /\ position \in {"askOfM", "afterAskOfM", "Done"}
    /\ processCallValue_0 \in BOOLEAN \union {None}
    /\ process_waiting \in BOOLEAN
====
