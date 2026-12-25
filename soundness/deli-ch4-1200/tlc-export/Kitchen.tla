---- MODULE Kitchen ----
EXTENDS Integers, Sequences

VARIABLES van, rail, grill, onHand, vanCalled, van_outbox, van_inbox, position

vars == <<van, rail, grill, onHand, vanCalled, van_outbox, van_inbox, position>>

Init ==
    /\ van = [called |-> FALSE, stopsMade |-> 0, position_route |-> "serveAnother", position_drive |-> "arrive"]
    /\ rail = <<>>
    /\ grill = [tag |-> "empty"]
    /\ onHand = (LET repeated == 2 IN [key \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> repeated])
    /\ vanCalled = FALSE
    /\ van_outbox = <<>>
    /\ van_inbox = <<>>
    /\ position = "prepare"

accept(number, item) ==
    /\ Len(van_inbox) = 0 \/ Len(van_inbox) + 1 <= 1
    /\ ~(\E slip3 \in {rail[i] : i \in DOMAIN rail} : slip3.number = number)
    /\ IF onHand[item] > 0 THEN IF [onHand EXCEPT ![item] = onHand[item] - 1][item] = 0 /\ ~vanCalled THEN rail' = Append(rail, [number |-> number, item |-> item]) /\ onHand' = [onHand EXCEPT ![item] = onHand[item] - 1] /\ vanCalled' = TRUE /\ van_inbox' = Append(van_inbox, [call |-> <<>>]) /\ UNCHANGED <<van, grill, van_outbox, position>> ELSE rail' = Append(rail, [number |-> number, item |-> item]) /\ onHand' = [onHand EXCEPT ![item] = onHand[item] - 1] /\ UNCHANGED <<van, grill, vanCalled, van_outbox, van_inbox, position>> ELSE UNCHANGED <<van, rail, grill, onHand, vanCalled, van_outbox, van_inbox, position>>

accept_defined == \A number \in {1, 2, 3} : \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : Len(van_inbox) = 0 \/ Len(van_inbox) + 1 <= 1 => (~(\E slip3 \in {rail[i] : i \in DOMAIN rail} : slip3.number = number) => item \in DOMAIN onHand /\ (onHand[item] > 0 => item \in DOMAIN onHand /\ item \in DOMAIN onHand /\ item \in DOMAIN [onHand EXCEPT ![item] = onHand[item] - 1]))

unload ==
    /\ Len(van_outbox) > 0
    /\ LET reply == van_outbox[0 + 1] IN LET arrival == reply IN onHand' = [item2 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(rail, LAMBDA slip5 : slip5.item = item2))] /\ vanCalled' = FALSE /\ van_outbox' = Tail(van_outbox) /\ UNCHANGED <<van, rail, grill, van_inbox, position>>

unload_defined == Len(van_outbox) > 0 => 0 \in 0..Len(van_outbox) - 1 /\ (LET reply == van_outbox[0 + 1] IN van_outbox /= <<>>)

van_receive ==
    /\ Len(van_inbox) > 0
    /\ LET message == van_inbox[0 + 1] IN ~van.called /\ (LET __write == [van EXCEPT !.called = TRUE] IN van' = [__write EXCEPT !.stopsMade = 0] /\ van_inbox' = Tail(van_inbox) /\ UNCHANGED <<rail, grill, onHand, vanCalled, van_outbox, position>>)

van_receive_defined == Len(van_inbox) > 0 => 0 \in 0..Len(van_inbox) - 1 /\ (LET message == van_inbox[0 + 1] IN van_inbox /= <<>>)

van_serveAnother ==
    /\ van.position_route = "serveAnother"
    /\ van.called /\ van.stopsMade < 2
    /\ LET __write2 == [van EXCEPT !.stopsMade = van.stopsMade + 1] IN van' = [__write2 EXCEPT !.position_route = "serveAnother"] /\ UNCHANGED <<rail, grill, onHand, vanCalled, van_outbox, van_inbox, position>>

van_arrive ==
    /\ Len(van_outbox) = 0 \/ Len(van_outbox) + 1 <= 1
    /\ van.position_drive = "arrive"
    /\ van.called /\ van.stopsMade >= 1
    /\ LET __write3 == [van EXCEPT !.called = FALSE] IN van' = [__write3 EXCEPT !.position_drive = "arrive"] /\ van_outbox' = Append(van_outbox, [arrived |-> <<>>]) /\ UNCHANGED <<rail, grill, onHand, vanCalled, van_inbox, position>>

prepare ==
    /\ position = "prepare"
    /\ ~Len(rail) = 0
    /\ grill' = [tag |-> "cooking", slip |-> rail[0 + 1]]
    /\ position' = "call"
    /\ UNCHANGED <<van, rail, onHand, vanCalled, van_outbox, van_inbox>>

prepare_defined == position = "prepare" => (~Len(rail) = 0 => 0 \in 0..Len(rail) - 1)

call ==
    /\ position = "call"
    /\ IF grill.tag = "cooking" THEN LET slip4 == grill.slip IN rail' = SelectSeq(rail, LAMBDA other : other.number /= slip4.number) /\ grill' = [tag |-> "empty"] /\ position' = "prepare" /\ UNCHANGED <<van, onHand, vanCalled, van_outbox, van_inbox>> ELSE position' = "prepare" /\ UNCHANGED <<van, rail, grill, onHand, vanCalled, van_outbox, van_inbox>>

call_defined == position = "call" => (grill.tag = "cooking" => grill.tag = "cooking")

Terminating ==
    /\ van.position_route = "Done"
    /\ van.position_drive = "Done"
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ \E number \in {1, 2, 3} : \E item \in {"blt", "grilledCheese", "reuben", "hotDog"} : accept(number, item)
    \/ unload
    \/ van_receive
    \/ van_serveAnother
    \/ van_arrive
    \/ prepare
    \/ call
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(unload) /\ WF_vars(van_receive) /\ WF_vars(van_serveAnother) /\ WF_vars(van_arrive) /\ WF_vars(prepare \/ call)

firstInFirstOut_defined == grill = [tag |-> "empty"] \/ 0 \in 0..Len(rail) - 1

firstInFirstOut == IF grill = [tag |-> "empty"] THEN TRUE ELSE grill = [tag |-> "cooking", slip |-> rail[0 + 1]]

neverOversold_defined == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : item \in DOMAIN onHand /\ (onHand[item] >= 0 => item \in DOMAIN onHand)

neverOversold == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : onHand[item] >= 0 /\ onHand[item] + Len(SelectSeq(rail, LAMBDA slip : slip.item = item)) <= 2

NoQueueOverfill == Len(van_outbox) <= 1 /\ Len(van_inbox) <= 1

van_outbox_takes ==
    /\ Len(van_outbox) > 0
    /\ LET reply == van_outbox[0 + 1] IN LET arrival == reply IN onHand' = [item2 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(rail, LAMBDA slip5 : slip5.item = item2))] /\ vanCalled' = FALSE /\ van_outbox' = Tail(van_outbox) /\ UNCHANGED <<van, rail, grill, van_inbox, position>>

van_inbox_takes ==
    /\ Len(van_inbox) > 0
    /\ LET message == van_inbox[0 + 1] IN ~van.called /\ (LET __write4 == [van EXCEPT !.called = TRUE] IN van' = [__write4 EXCEPT !.stopsMade = 0] /\ van_inbox' = Tail(van_inbox) /\ UNCHANGED <<rail, grill, onHand, vanCalled, van_outbox, position>>)

NoUnacceptedMessage ==
    /\ van_outbox = <<>> \/ ENABLED van_outbox_takes
    /\ van_inbox = <<>> \/ ENABLED van_inbox_takes

NoStuckMailbox == van_outbox /= <<>> \/ van_inbox /= <<>> => ENABLED ((\E number \in {1, 2, 3} : \E item \in {"blt", "grilledCheese", "reuben", "hotDog"} : accept(number, item)) \/ unload \/ van_receive \/ van_serveAnother \/ van_arrive \/ prepare \/ call)

everySlipIsCalled == \A number \in {1, 2, 3} : []<>~(\E slip2 \in {rail[i] : i \in DOMAIN rail} : slip2.number = number)

TypeOK ==
    /\ van \in [called: BOOLEAN, stopsMade: Int, position_route: {"serveAnother", "Done"}, position_drive: {"arrive", "Done"}]
    /\ rail \in Seq([number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}])
    /\ IF grill.tag = "empty" THEN DOMAIN grill = {"tag"} ELSE IF grill.tag = "cooking" THEN DOMAIN grill = {"tag", "slip"} /\ grill.slip \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE
    /\ \A key5 \in DOMAIN onHand : key5 \in {"blt", "grilledCheese", "reuben", "hotDog"} /\ onHand[key5] \in Int
    /\ vanCalled \in BOOLEAN
    /\ DOMAIN van_outbox = 1..Len(van_outbox) /\ (\A position6 \in DOMAIN van_outbox : IF DOMAIN van_outbox[position6] = {"arrived"} THEN van_outbox[position6].arrived = <<>> ELSE FALSE)
    /\ DOMAIN van_inbox = 1..Len(van_inbox) /\ (\A position7 \in DOMAIN van_inbox : IF DOMAIN van_inbox[position7] = {"call"} THEN van_inbox[position7].call = <<>> ELSE FALSE)
    /\ position \in {"prepare", "call", "Done"}
====
