---- MODULE C_BusyForever ----
EXTENDS Integers, Sequences, TLC

CONSTANT M_BusyIDs

VARIABLES ms, heard, ms_outbox, ms_inbox

vars == <<ms, heard, ms_outbox, ms_inbox>>

Init ==
    /\ ms = <<>>
    /\ heard = FALSE
    /\ ms_outbox = <<>>
    /\ ms_inbox = <<>>

add(id) == LET ms_outbox_before == ms_outbox IN LET ms_inbox_before == ms_inbox IN id \notin DOMAIN ms /\ (LET copyKey == id IN IF copyKey \notin DOMAIN ms THEN (\A recipient \in DOMAIN (copyKey :> <<>> @@ ms_outbox) : IF Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((copyKey :> <<>> @@ ms_outbox)[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) THEN TRUE ELSE Len((copyKey :> <<>> @@ ms_outbox)[recipient]) <= 1) /\ (\A recipient2 \in DOMAIN (copyKey :> <<>> @@ ms_inbox) : IF Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((copyKey :> <<>> @@ ms_inbox)[recipient2]) <= Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) THEN TRUE ELSE Len((copyKey :> <<>> @@ ms_inbox)[recipient2]) <= 1) /\ ms' = copyKey :> [s |-> [b |-> FALSE, position |-> "spin"], rung |-> FALSE] @@ ms /\ ms_outbox' = copyKey :> <<>> @@ ms_outbox /\ ms_inbox' = copyKey :> <<>> @@ ms_inbox /\ UNCHANGED heard ELSE (\A recipient \in DOMAIN ms_outbox : IF Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 THEN TRUE ELSE IF Len(ms_outbox[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) THEN TRUE ELSE Len(ms_outbox[recipient]) <= 1) /\ (\A recipient2 \in DOMAIN ms_inbox : IF Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) = 0 THEN TRUE ELSE IF Len(ms_inbox[recipient2]) <= Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) THEN TRUE ELSE Len(ms_inbox[recipient2]) <= 1) /\ UNCHANGED <<ms, heard, ms_outbox, ms_inbox>>)

add_defined == \A id \in M_BusyIDs : LET ms_outbox_before == ms_outbox IN LET ms_inbox_before == ms_inbox IN id \notin DOMAIN ms => (LET copyKey == id IN IF copyKey \notin DOMAIN ms THEN (\A recipient \in DOMAIN (copyKey :> <<>> @@ ms_outbox) : Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 \/ (recipient \in DOMAIN (copyKey :> <<>> @@ ms_outbox) /\ (Len((copyKey :> <<>> @@ ms_outbox)[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) \/ recipient \in DOMAIN (copyKey :> <<>> @@ ms_outbox)))) /\ ((\A recipient \in DOMAIN (copyKey :> <<>> @@ ms_outbox) : IF Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((copyKey :> <<>> @@ ms_outbox)[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) THEN TRUE ELSE Len((copyKey :> <<>> @@ ms_outbox)[recipient]) <= 1) => (\A recipient2 \in DOMAIN (copyKey :> <<>> @@ ms_inbox) : Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) = 0 \/ (recipient2 \in DOMAIN (copyKey :> <<>> @@ ms_inbox) /\ (Len((copyKey :> <<>> @@ ms_inbox)[recipient2]) <= Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) \/ recipient2 \in DOMAIN (copyKey :> <<>> @@ ms_inbox))))) ELSE (\A recipient \in DOMAIN ms_outbox : Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 \/ (recipient \in DOMAIN ms_outbox /\ (Len(ms_outbox[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) \/ recipient \in DOMAIN ms_outbox))) /\ ((\A recipient \in DOMAIN ms_outbox : IF Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) = 0 THEN TRUE ELSE IF Len(ms_outbox[recipient]) <= Len(IF recipient \in DOMAIN ms_outbox_before THEN ms_outbox_before[recipient] ELSE <<>>) THEN TRUE ELSE Len(ms_outbox[recipient]) <= 1) => (\A recipient2 \in DOMAIN ms_inbox : Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) = 0 \/ (recipient2 \in DOMAIN ms_inbox /\ (Len(ms_inbox[recipient2]) <= Len(IF recipient2 \in DOMAIN ms_inbox_before THEN ms_inbox_before[recipient2] ELSE <<>>) \/ recipient2 \in DOMAIN ms_inbox)))))

poke(id) == LET ms_inbox_before2 == ms_inbox IN ~id \notin DOMAIN ms /\ (LET copyKey2 == id IN (~copyKey2 \in DOMAIN ms \/ Len(IF copyKey2 \in DOMAIN ms_inbox THEN ms_inbox[copyKey2] ELSE <<>>) + 1 <= 1) /\ (IF copyKey2 \in DOMAIN ms THEN (\A recipient3 \in DOMAIN (copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox) : IF Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox)[recipient3]) <= Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) THEN TRUE ELSE Len((copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox)[recipient3]) <= 1) /\ ms_inbox' = copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox /\ UNCHANGED <<ms, heard, ms_outbox>> ELSE (\A recipient3 \in DOMAIN ms_inbox : IF Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) = 0 THEN TRUE ELSE IF Len(ms_inbox[recipient3]) <= Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) THEN TRUE ELSE Len(ms_inbox[recipient3]) <= 1) /\ UNCHANGED <<ms, heard, ms_outbox, ms_inbox>>))

poke_defined == \A id \in M_BusyIDs : LET ms_inbox_before2 == ms_inbox IN ~id \notin DOMAIN ms => (LET copyKey2 == id IN ~copyKey2 \in DOMAIN ms \/ Len(IF copyKey2 \in DOMAIN ms_inbox THEN ms_inbox[copyKey2] ELSE <<>>) + 1 <= 1 => (IF copyKey2 \in DOMAIN ms THEN copyKey2 \in DOMAIN ms_inbox /\ (\A recipient3 \in DOMAIN (copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox) : Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) = 0 \/ (recipient3 \in DOMAIN (copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox) /\ (Len((copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox)[recipient3]) <= Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) \/ recipient3 \in DOMAIN (copyKey2 :> Append(ms_inbox[copyKey2], [ring |-> <<>>]) @@ ms_inbox)))) ELSE \A recipient3 \in DOMAIN ms_inbox : Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) = 0 \/ (recipient3 \in DOMAIN ms_inbox /\ (Len(ms_inbox[recipient3]) <= Len(IF recipient3 \in DOMAIN ms_inbox_before2 THEN ms_inbox_before2[recipient3] ELSE <<>>) \/ recipient3 \in DOMAIN ms_inbox))))

memberSaid(copyID) == LET ms_outbox_before2 == ms_outbox IN copyID \in DOMAIN ms /\ (LET id == copyID IN Len(ms_outbox[id]) > 0 /\ (LET reply == ms_outbox[id][0 + 1] IN LET output == reply IN LET id2 == id IN (\A recipient4 \in DOMAIN (id :> Tail(ms_outbox[id]) @@ ms_outbox) : IF Len(IF recipient4 \in DOMAIN ms_outbox_before2 THEN ms_outbox_before2[recipient4] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((id :> Tail(ms_outbox[id]) @@ ms_outbox)[recipient4]) <= Len(IF recipient4 \in DOMAIN ms_outbox_before2 THEN ms_outbox_before2[recipient4] ELSE <<>>) THEN TRUE ELSE Len((id :> Tail(ms_outbox[id]) @@ ms_outbox)[recipient4]) <= 1) /\ heard' = TRUE /\ ms_outbox' = id :> Tail(ms_outbox[id]) @@ ms_outbox /\ UNCHANGED <<ms, ms_inbox>>))

memberSaid_defined == \A copyID \in M_BusyIDs : LET ms_outbox_before2 == ms_outbox IN copyID \in DOMAIN ms => (LET id == copyID IN id \in DOMAIN ms_outbox /\ (Len(ms_outbox[id]) > 0 => id \in DOMAIN ms_outbox /\ 0 \in 0..Len(ms_outbox[id]) - 1 /\ (LET reply == ms_outbox[id][0 + 1] IN id \in DOMAIN ms_outbox /\ ms_outbox[id] /= <<>> /\ (LET output == reply IN LET id2 == id IN \A recipient4 \in DOMAIN (id :> Tail(ms_outbox[id]) @@ ms_outbox) : Len(IF recipient4 \in DOMAIN ms_outbox_before2 THEN ms_outbox_before2[recipient4] ELSE <<>>) = 0 \/ (recipient4 \in DOMAIN (id :> Tail(ms_outbox[id]) @@ ms_outbox) /\ (Len((id :> Tail(ms_outbox[id]) @@ ms_outbox)[recipient4]) <= Len(IF recipient4 \in DOMAIN ms_outbox_before2 THEN ms_outbox_before2[recipient4] ELSE <<>>) \/ recipient4 \in DOMAIN (id :> Tail(ms_outbox[id]) @@ ms_outbox)))))))

ms_receive(copyID) == LET ms_outbox_before3 == ms_outbox IN LET ms_inbox_before3 == ms_inbox IN copyID \in DOMAIN ms /\ (LET id == copyID IN Len(ms_inbox[id]) > 0 /\ (LET message == ms_inbox[id][0 + 1] IN (\A recipient5 \in DOMAIN (id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox) : IF Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)[recipient5]) <= Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) THEN TRUE ELSE Len((id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)[recipient5]) <= 1) /\ (\A recipient6 \in DOMAIN (id :> Tail(ms_inbox[id]) @@ ms_inbox) : IF Len(IF recipient6 \in DOMAIN ms_inbox_before3 THEN ms_inbox_before3[recipient6] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((id :> Tail(ms_inbox[id]) @@ ms_inbox)[recipient6]) <= Len(IF recipient6 \in DOMAIN ms_inbox_before3 THEN ms_inbox_before3[recipient6] ELSE <<>>) THEN TRUE ELSE Len((id :> Tail(ms_inbox[id]) @@ ms_inbox)[recipient6]) <= 1) /\ ms' = id :> [ms[id] EXCEPT !.rung = TRUE] @@ ms /\ ms_outbox' = id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox /\ ms_inbox' = id :> Tail(ms_inbox[id]) @@ ms_inbox /\ UNCHANGED heard))

ms_receive_defined == \A copyID \in M_BusyIDs : LET ms_outbox_before3 == ms_outbox IN LET ms_inbox_before3 == ms_inbox IN copyID \in DOMAIN ms => (LET id == copyID IN id \in DOMAIN ms_inbox /\ (Len(ms_inbox[id]) > 0 => id \in DOMAIN ms_inbox /\ 0 \in 0..Len(ms_inbox[id]) - 1 /\ (LET message == ms_inbox[id][0 + 1] IN id \in DOMAIN ms_inbox /\ ms_inbox[id] /= <<>> /\ (id \in DOMAIN ms /\ (id \in DOMAIN ms_outbox /\ ((\A recipient5 \in DOMAIN (id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox) : Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) = 0 \/ (recipient5 \in DOMAIN (id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox) /\ (Len((id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)[recipient5]) <= Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) \/ recipient5 \in DOMAIN (id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)))) /\ ((\A recipient5 \in DOMAIN (id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox) : IF Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) = 0 THEN TRUE ELSE IF Len((id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)[recipient5]) <= Len(IF recipient5 \in DOMAIN ms_outbox_before3 THEN ms_outbox_before3[recipient5] ELSE <<>>) THEN TRUE ELSE Len((id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox)[recipient5]) <= 1) => (\A recipient6 \in DOMAIN (id :> Tail(ms_inbox[id]) @@ ms_inbox) : Len(IF recipient6 \in DOMAIN ms_inbox_before3 THEN ms_inbox_before3[recipient6] ELSE <<>>) = 0 \/ (recipient6 \in DOMAIN (id :> Tail(ms_inbox[id]) @@ ms_inbox) /\ (Len((id :> Tail(ms_inbox[id]) @@ ms_inbox)[recipient6]) <= Len(IF recipient6 \in DOMAIN ms_inbox_before3 THEN ms_inbox_before3[recipient6] ELSE <<>>) \/ recipient6 \in DOMAIN (id :> Tail(ms_inbox[id]) @@ ms_inbox)))))))))))

ms_s_spin(copyID) ==
    /\ copyID \in DOMAIN ms
    /\ LET id == copyID IN ms[id].s.position = "spin" /\ (LET __write == id :> [ms[id] EXCEPT !.s = [ms[id].s EXCEPT !.b = ~ms[id].s.b]] @@ ms IN ms' = id :> [__write[id] EXCEPT !.s = [__write[id].s EXCEPT !.position = "spin"]] @@ __write /\ UNCHANGED <<heard, ms_outbox, ms_inbox>>)

ms_s_spin_defined == \A copyID \in M_BusyIDs : copyID \in DOMAIN ms => (LET id == copyID IN id \in DOMAIN ms /\ (ms[id].s.position = "spin" => id \in DOMAIN ms /\ (id \in DOMAIN ms /\ id \in DOMAIN ms) /\ (LET __write == id :> [ms[id] EXCEPT !.s = [ms[id].s EXCEPT !.b = ~ms[id].s.b]] @@ ms IN id \in DOMAIN __write /\ id \in DOMAIN __write)))

Terminating ==
    /\ \A id \in DOMAIN ms : ms[id].s.position = "Done"
    /\ ~ENABLED (\E id \in M_BusyIDs : add(id))
    /\ ~ENABLED (\E id \in M_BusyIDs : poke(id))
    /\ ~ENABLED (\E copyID \in M_BusyIDs : memberSaid(copyID))
    /\ ~ENABLED (\E copyID \in M_BusyIDs : ms_receive(copyID))
    /\ ~ENABLED (\E copyID \in M_BusyIDs : ms_s_spin(copyID))
    /\ UNCHANGED vars

Next ==
    \/ \E id \in M_BusyIDs : add(id)
    \/ \E id \in M_BusyIDs : poke(id)
    \/ \E copyID \in M_BusyIDs : memberSaid(copyID)
    \/ \E copyID \in M_BusyIDs : ms_receive(copyID)
    \/ \E copyID \in M_BusyIDs : ms_s_spin(copyID)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A copyID \in M_BusyIDs : WF_vars(memberSaid(copyID))) /\ (\A copyID \in M_BusyIDs : WF_vars(ms_receive(copyID))) /\ (\A copyID \in M_BusyIDs : WF_vars(ms_s_spin(copyID)))

NoQueueOverfill_defined == (\A recipient7 \in DOMAIN ms_outbox : recipient7 \in DOMAIN ms_outbox) /\ ((\A recipient7 \in DOMAIN ms_outbox : Len(ms_outbox[recipient7]) <= 1) => (\A recipient8 \in DOMAIN ms_inbox : recipient8 \in DOMAIN ms_inbox))

NoQueueOverfill == (\A recipient7 \in DOMAIN ms_outbox : Len(ms_outbox[recipient7]) <= 1) /\ (\A recipient8 \in DOMAIN ms_inbox : Len(ms_inbox[recipient8]) <= 1)

ms_outbox_takes(i) ==
    /\ i \in DOMAIN ms
    /\ LET id == i IN Len(ms_outbox[id]) > 0 /\ (LET reply == ms_outbox[id][0 + 1] IN LET output == reply IN LET id2 == id IN heard' = TRUE /\ ms_outbox' = id :> Tail(ms_outbox[id]) @@ ms_outbox /\ UNCHANGED <<ms, ms_inbox>>)

ms_inbox_takes(i) ==
    /\ i \in DOMAIN ms
    /\ LET id == i IN Len(ms_inbox[id]) > 0 /\ (LET message == ms_inbox[id][0 + 1] IN ms' = id :> [ms[id] EXCEPT !.rung = TRUE] @@ ms /\ ms_outbox' = id :> Append(ms_outbox[id], [done |-> <<>>]) @@ ms_outbox /\ ms_inbox' = id :> Tail(ms_inbox[id]) @@ ms_inbox /\ UNCHANGED heard)

NoUnacceptedMessage ==
    /\ \A i \in DOMAIN ms_outbox : ms_outbox[i] = <<>> \/ ENABLED ms_outbox_takes(i)
    /\ \A i \in DOMAIN ms_inbox : ms_inbox[i] = <<>> \/ ENABLED ms_inbox_takes(i)

NoStuckMailbox == (\E i \in DOMAIN ms_outbox : ms_outbox[i] /= <<>>) \/ (\E i \in DOMAIN ms_inbox : ms_inbox[i] /= <<>>) => ENABLED ((\E id \in M_BusyIDs : add(id)) \/ (\E id \in M_BusyIDs : poke(id)) \/ (\E copyID \in M_BusyIDs : memberSaid(copyID)) \/ (\E copyID \in M_BusyIDs : ms_receive(copyID)) \/ (\E copyID \in M_BusyIDs : ms_s_spin(copyID)))

TypeOK ==
    /\ \A key2 \in DOMAIN ms : key2 \in M_BusyIDs /\ ms[key2] \in [s: [b: BOOLEAN, position: {"spin", "Done"}], rung: BOOLEAN]
    /\ heard \in BOOLEAN
    /\ \A key3 \in DOMAIN ms_outbox : key3 \in M_BusyIDs /\ (DOMAIN ms_outbox[key3] = 1..Len(ms_outbox[key3]) /\ (\A position4 \in DOMAIN ms_outbox[key3] : IF DOMAIN ms_outbox[key3][position4] = {"done"} THEN ms_outbox[key3][position4].done = <<>> ELSE FALSE))
    /\ \A key5 \in DOMAIN ms_inbox : key5 \in M_BusyIDs /\ (DOMAIN ms_inbox[key5] = 1..Len(ms_inbox[key5]) /\ (\A position6 \in DOMAIN ms_inbox[key5] : IF DOMAIN ms_inbox[key5][position6] = {"ring"} THEN ms_inbox[key5][position6].ring = <<>> ELSE FALSE))
====
