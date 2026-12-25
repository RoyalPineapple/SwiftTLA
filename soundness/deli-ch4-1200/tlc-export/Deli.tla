---- MODULE Deli ----
EXTENDS FiniteSets, Integers, Sequences

CONSTANT menu

VARIABLES kitchen, counter, kitchen_outbox, kitchen_inbox

vars == <<kitchen, counter, kitchen_outbox, kitchen_inbox>>

Init ==
    /\ kitchen = [van |-> [called |-> FALSE, stopsMade |-> 0, position_route |-> "serveAnother", position_drive |-> "arrive"], rail |-> <<>>, grill |-> [tag |-> "empty"], onHand |-> LET repeated == 2 IN [key \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> repeated], vanCalled |-> FALSE, van_outbox |-> <<>>, van_inbox |-> <<>>, position |-> "prepare"]
    /\ counter = [rack |-> <<1, 2, 3>>, toGoWindow |-> {}]
    /\ kitchen_outbox = <<>>
    /\ kitchen_inbox = <<>>

order(item) ==
    /\ Len(kitchen_inbox) = 0 \/ Len(kitchen_inbox) + 1 <= 5
    /\ LET item2 == item IN ~Len(counter.rack) = 0 /\ (LET number3 == counter.rack[0 + 1] IN counter' = [counter EXCEPT !.rack = SubSeq(counter.rack, 1, 0) \o SubSeq(counter.rack, 0 + 2, Len(counter.rack))] /\ kitchen_inbox' = Append(kitchen_inbox, [accept |-> [number |-> number3, item |-> item2]]) /\ UNCHANGED <<kitchen, kitchen_outbox>>)

order_defined == \A item \in menu : Len(kitchen_inbox) = 0 \/ Len(kitchen_inbox) + 1 <= 5 => (LET item2 == item IN ~Len(counter.rack) = 0 => 0 \in 0..Len(counter.rack) - 1 /\ (LET number3 == counter.rack[0 + 1] IN 0 \in 0..Len(counter.rack) - 1))

pickup(number) == LET number4 == number IN (\E bag2 \in counter.toGoWindow : bag2.number = number4) /\ (LET bag3 == CHOOSE bag4 \in counter.toGoWindow : bag4.number = number4 IN LET __write == [counter EXCEPT !.toGoWindow = counter.toGoWindow \ {bag3}] IN LET output == [sandwich |-> [number |-> number4, item |-> bag3.contents]] IN LET number5 == output.sandwich.number IN LET item3 == output.sandwich.item IN counter' = [__write EXCEPT !.rack = SubSeq(__write.rack, 1, 0) \o <<number4>> \o SubSeq(__write.rack, 0 + 1, Len(__write.rack))] /\ UNCHANGED <<kitchen, kitchen_outbox, kitchen_inbox>>)

pickup_defined == \A number \in {1, 2, 3} : LET number4 == number IN (\E bag2 \in counter.toGoWindow : bag2.number = number4) => Cardinality({bag4 \in counter.toGoWindow : bag4.number = number4}) = 1 /\ (LET bag3 == CHOOSE bag4 \in counter.toGoWindow : bag4.number = number4 IN LET __write == [counter EXCEPT !.toGoWindow = counter.toGoWindow \ {bag3}] IN 0 \in 0..Len(__write.rack) /\ (LET output == [sandwich |-> [number |-> number4, item |-> bag3.contents]] IN DOMAIN output = {"sandwich"} /\ (LET number5 == output.sandwich.number IN DOMAIN output = {"sandwich"})))

kitchen_unload ==
    /\ Len(kitchen.van_outbox) > 0
    /\ LET reply == kitchen.van_outbox[0 + 1] IN LET __write2 == [kitchen EXCEPT !.van_outbox = Tail(kitchen.van_outbox)] IN LET arrival == reply IN LET __write3 == [__write2 EXCEPT !.onHand = [item4 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(__write2.rail, LAMBDA slip3 : slip3.item = item4))]] IN kitchen' = [__write3 EXCEPT !.vanCalled = FALSE] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_unload_defined == Len(kitchen.van_outbox) > 0 => 0 \in 0..Len(kitchen.van_outbox) - 1 /\ (LET reply == kitchen.van_outbox[0 + 1] IN kitchen.van_outbox /= <<>>)

kitchen_van_receive ==
    /\ Len(kitchen.van_inbox) > 0
    /\ LET message == kitchen.van_inbox[0 + 1] IN LET __write4 == [kitchen EXCEPT !.van_inbox = Tail(kitchen.van_inbox)] IN ~__write4.van.called /\ (LET __write5 == [__write4 EXCEPT !.van = [__write4.van EXCEPT !.called = TRUE]] IN kitchen' = [__write5 EXCEPT !.van = [__write5.van EXCEPT !.stopsMade = 0]] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>)

kitchen_van_receive_defined == Len(kitchen.van_inbox) > 0 => 0 \in 0..Len(kitchen.van_inbox) - 1 /\ (LET message == kitchen.van_inbox[0 + 1] IN kitchen.van_inbox /= <<>>)

kitchenSaid ==
    /\ Len(kitchen_outbox) > 0
    /\ LET reply2 == kitchen_outbox[0 + 1] IN LET call == reply2 IN IF DOMAIN call = {"taken"} THEN LET number11 == call.taken.number IN LET number12 == number11 IN LET output4 == [buzzer |-> [number |-> number12]] IN LET number13 == output4.buzzer.number IN kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, counter, kitchen_inbox>> ELSE IF DOMAIN call = {"eightySixed"} THEN LET number9 == call.eightySixed.number IN LET item5 == call.eightySixed.item IN LET number10 == number9 IN LET item6 == item5 IN LET output3 == [eightySixed |-> [item |-> item6]] IN LET item7 == output3.eightySixed.item IN counter' = [counter EXCEPT !.rack = SubSeq(counter.rack, 1, 0) \o <<number10>> \o SubSeq(counter.rack, 0 + 1, Len(counter.rack))] /\ kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, kitchen_inbox>> ELSE LET number6 == call.ready.number IN LET ordered == call.ready.ordered IN LET made == call.ready.made IN LET number7 == number6 IN LET ordered2 == ordered IN LET made2 == made IN LET output2 == [ready |-> [number |-> number7]] IN LET number8 == output2.ready.number IN counter' = [counter EXCEPT !.toGoWindow = counter.toGoWindow \union {[number |-> number7, ordered |-> ordered2, contents |-> made2]}] /\ kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, kitchen_inbox>>

kitchenSaid_defined == Len(kitchen_outbox) > 0 => 0 \in 0..Len(kitchen_outbox) - 1 /\ (LET reply2 == kitchen_outbox[0 + 1] IN kitchen_outbox /= <<>> /\ (LET call == reply2 IN IF DOMAIN call = {"taken"} THEN DOMAIN call = {"taken"} /\ (LET number11 == call.taken.number IN LET number12 == number11 IN LET output4 == [buzzer |-> [number |-> number12]] IN DOMAIN output4 = {"buzzer"}) ELSE IF DOMAIN call = {"eightySixed"} THEN DOMAIN call = {"eightySixed"} /\ (LET number9 == call.eightySixed.number IN DOMAIN call = {"eightySixed"} /\ (LET item5 == call.eightySixed.item IN LET number10 == number9 IN LET item6 == item5 IN 0 \in 0..Len(counter.rack) /\ (LET output3 == [eightySixed |-> [item |-> item6]] IN DOMAIN output3 = {"eightySixed"}))) ELSE DOMAIN call = {"ready"} /\ (LET number6 == call.ready.number IN DOMAIN call = {"ready"} /\ (LET ordered == call.ready.ordered IN DOMAIN call = {"ready"} /\ (LET made == call.ready.made IN LET number7 == number6 IN LET ordered2 == ordered IN LET made2 == made IN LET output2 == [ready |-> [number |-> number7]] IN DOMAIN output2 = {"ready"})))))

kitchen_receive ==
    /\ Len(kitchen_outbox) = 0 \/ Len(kitchen_outbox) + 1 <= 5
    /\ Len(kitchen.van_inbox) = 0 \/ Len(kitchen.van_inbox) + 1 <= 1
    /\ Len(kitchen_inbox) > 0
    /\ LET message2 == kitchen_inbox[0 + 1] IN LET number14 == message2.accept.number IN LET item8 == message2.accept.item IN ~(\E slip5 \in {kitchen.rail[i] : i \in DOMAIN kitchen.rail} : slip5.number = number14) /\ (IF kitchen.onHand[item8] > 0 THEN LET __write6 == [kitchen EXCEPT !.onHand = [kitchen.onHand EXCEPT ![item8] = kitchen.onHand[item8] - 1]] IN LET __write7 == [__write6 EXCEPT !.rail = Append(__write6.rail, [number |-> number14, item |-> item8])] IN IF __write7.onHand[item8] = 0 /\ ~__write7.vanCalled THEN LET __write8 == [__write7 EXCEPT !.vanCalled = TRUE] IN kitchen' = [__write8 EXCEPT !.van_inbox = Append(__write8.van_inbox, [call |-> <<>>])] /\ kitchen_outbox' = Append(kitchen_outbox, [taken |-> [number |-> number14]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED counter ELSE kitchen' = __write7 /\ kitchen_outbox' = Append(kitchen_outbox, [taken |-> [number |-> number14]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED counter ELSE kitchen_outbox' = Append(kitchen_outbox, [eightySixed |-> [number |-> number14, item |-> item8]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED <<kitchen, counter>>)

kitchen_receive_defined == Len(kitchen_outbox) = 0 \/ Len(kitchen_outbox) + 1 <= 5 => (Len(kitchen.van_inbox) = 0 \/ Len(kitchen.van_inbox) + 1 <= 1 => (Len(kitchen_inbox) > 0 => 0 \in 0..Len(kitchen_inbox) - 1 /\ (LET message2 == kitchen_inbox[0 + 1] IN kitchen_inbox /= <<>> /\ (DOMAIN message2 = {"accept"} /\ (LET number14 == message2.accept.number IN DOMAIN message2 = {"accept"} /\ (LET item8 == message2.accept.item IN ~(\E slip5 \in {kitchen.rail[i] : i \in DOMAIN kitchen.rail} : slip5.number = number14) => item8 \in DOMAIN kitchen.onHand /\ (kitchen.onHand[item8] > 0 => item8 \in DOMAIN kitchen.onHand /\ item8 \in DOMAIN kitchen.onHand /\ (LET __write6 == [kitchen EXCEPT !.onHand = [kitchen.onHand EXCEPT ![item8] = kitchen.onHand[item8] - 1]] IN LET __write7 == [__write6 EXCEPT !.rail = Append(__write6.rail, [number |-> number14, item |-> item8])] IN item8 \in DOMAIN __write7.onHand))))))))

kitchen_van_serveAnother ==
    /\ kitchen.van.position_route = "serveAnother"
    /\ kitchen.van.called /\ kitchen.van.stopsMade < 2
    /\ LET __write9 == [kitchen EXCEPT !.van = [kitchen.van EXCEPT !.stopsMade = kitchen.van.stopsMade + 1]] IN kitchen' = [__write9 EXCEPT !.van = [__write9.van EXCEPT !.position_route = "serveAnother"]] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_van_arrive ==
    /\ Len(kitchen.van_outbox) = 0 \/ Len(kitchen.van_outbox) + 1 <= 1
    /\ kitchen.van.position_drive = "arrive"
    /\ kitchen.van.called /\ kitchen.van.stopsMade >= 1
    /\ LET __write10 == [kitchen EXCEPT !.van = [kitchen.van EXCEPT !.called = FALSE]] IN LET __write11 == [__write10 EXCEPT !.van_outbox = Append(__write10.van_outbox, [arrived |-> <<>>])] IN kitchen' = [__write11 EXCEPT !.van = [__write11.van EXCEPT !.position_drive = "arrive"]] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_prepare ==
    /\ kitchen.position = "prepare"
    /\ ~Len(kitchen.rail) = 0
    /\ LET __write12 == [kitchen EXCEPT !.grill = [tag |-> "cooking", slip |-> kitchen.rail[0 + 1]]] IN kitchen' = [__write12 EXCEPT !.position = "call"] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_prepare_defined == kitchen.position = "prepare" => (~Len(kitchen.rail) = 0 => 0 \in 0..Len(kitchen.rail) - 1)

kitchen_call ==
    /\ Len(kitchen_outbox) = 0 \/ Len(kitchen_outbox) + 1 <= 5
    /\ kitchen.position = "call"
    /\ IF kitchen.grill.tag = "cooking" THEN LET slip4 == kitchen.grill.slip IN LET __write13 == [kitchen EXCEPT !.rail = SelectSeq(kitchen.rail, LAMBDA other2 : other2.number /= slip4.number)] IN LET __write14 == [__write13 EXCEPT !.grill = [tag |-> "empty"]] IN kitchen' = [__write14 EXCEPT !.position = "prepare"] /\ kitchen_outbox' = Append(kitchen_outbox, [ready |-> [number |-> slip4.number, ordered |-> slip4.item, made |-> slip4.item]]) /\ UNCHANGED <<counter, kitchen_inbox>> ELSE kitchen' = [kitchen EXCEPT !.position = "prepare"] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_call_defined == Len(kitchen_outbox) = 0 \/ Len(kitchen_outbox) + 1 <= 5 => (kitchen.position = "call" => (kitchen.grill.tag = "cooking" => kitchen.grill.tag = "cooking"))

Terminating ==
    /\ kitchen.van.position_route = "Done"
    /\ kitchen.van.position_drive = "Done"
    /\ kitchen.position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ \E item \in menu : order(item)
    \/ \E number \in {1, 2, 3} : pickup(number)
    \/ kitchen_unload
    \/ kitchen_van_receive
    \/ kitchenSaid
    \/ kitchen_receive
    \/ kitchen_van_serveAnother
    \/ kitchen_van_arrive
    \/ kitchen_prepare
    \/ kitchen_call
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(kitchen_unload) /\ WF_vars(kitchen_van_receive) /\ WF_vars(kitchenSaid) /\ WF_vars(kitchen_receive) /\ WF_vars(kitchen_van_serveAnother) /\ WF_vars(kitchen_van_arrive) /\ WF_vars(kitchen_prepare \/ kitchen_call)

kitchen_firstInFirstOut_defined == kitchen.grill = [tag |-> "empty"] \/ 0 \in 0..Len(kitchen.rail) - 1

kitchen_firstInFirstOut == IF kitchen.grill = [tag |-> "empty"] THEN TRUE ELSE kitchen.grill = [tag |-> "cooking", slip |-> kitchen.rail[0 + 1]]

kitchen_neverOversold_defined == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : item \in DOMAIN kitchen.onHand /\ (kitchen.onHand[item] >= 0 => item \in DOMAIN kitchen.onHand)

kitchen_neverOversold == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : kitchen.onHand[item] >= 0 /\ kitchen.onHand[item] + Len(SelectSeq(kitchen.rail, LAMBDA slip : slip.item = item)) <= 2

kitchen_NoQueueOverfill == Len(kitchen.van_outbox) <= 1 /\ Len(kitchen.van_inbox) <= 1

rightSandwich == \A bag \in counter.toGoWindow : bag.contents = bag.ordered

noBuzzerTwice == \A number \in {1, 2, 3} : Len(SelectSeq(counter.rack, LAMBDA other : other = number)) <= 1

NoQueueOverfill == Len(kitchen_outbox) <= 5 /\ Len(kitchen_inbox) <= 5

kitchen_van_outbox_takes ==
    /\ Len(kitchen.van_outbox) > 0
    /\ LET reply == kitchen.van_outbox[0 + 1] IN LET __write15 == [kitchen EXCEPT !.van_outbox = Tail(kitchen.van_outbox)] IN LET arrival == reply IN LET __write16 == [__write15 EXCEPT !.onHand = [item4 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(__write15.rail, LAMBDA slip3 : slip3.item = item4))]] IN kitchen' = [__write16 EXCEPT !.vanCalled = FALSE] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>

kitchen_van_inbox_takes ==
    /\ Len(kitchen.van_inbox) > 0
    /\ LET message == kitchen.van_inbox[0 + 1] IN LET __write17 == [kitchen EXCEPT !.van_inbox = Tail(kitchen.van_inbox)] IN ~__write17.van.called /\ (LET __write18 == [__write17 EXCEPT !.van = [__write17.van EXCEPT !.called = TRUE]] IN kitchen' = [__write18 EXCEPT !.van = [__write18.van EXCEPT !.stopsMade = 0]] /\ UNCHANGED <<counter, kitchen_outbox, kitchen_inbox>>)

kitchen_outbox_takes ==
    /\ Len(kitchen_outbox) > 0
    /\ LET reply2 == kitchen_outbox[0 + 1] IN LET call == reply2 IN IF DOMAIN call = {"taken"} THEN LET number11 == call.taken.number IN LET number12 == number11 IN LET output4 == [buzzer |-> [number |-> number12]] IN LET number13 == output4.buzzer.number IN kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, counter, kitchen_inbox>> ELSE IF DOMAIN call = {"eightySixed"} THEN LET number9 == call.eightySixed.number IN LET item5 == call.eightySixed.item IN LET number10 == number9 IN LET item6 == item5 IN LET output3 == [eightySixed |-> [item |-> item6]] IN LET item7 == output3.eightySixed.item IN counter' = [counter EXCEPT !.rack = SubSeq(counter.rack, 1, 0) \o <<number10>> \o SubSeq(counter.rack, 0 + 1, Len(counter.rack))] /\ kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, kitchen_inbox>> ELSE LET number6 == call.ready.number IN LET ordered == call.ready.ordered IN LET made == call.ready.made IN LET number7 == number6 IN LET ordered2 == ordered IN LET made2 == made IN LET output2 == [ready |-> [number |-> number7]] IN LET number8 == output2.ready.number IN counter' = [counter EXCEPT !.toGoWindow = counter.toGoWindow \union {[number |-> number7, ordered |-> ordered2, contents |-> made2]}] /\ kitchen_outbox' = Tail(kitchen_outbox) /\ UNCHANGED <<kitchen, kitchen_inbox>>

kitchen_inbox_takes ==
    /\ Len(kitchen_inbox) > 0
    /\ LET message2 == kitchen_inbox[0 + 1] IN LET number14 == message2.accept.number IN LET item8 == message2.accept.item IN ~(\E slip5 \in {kitchen.rail[i] : i \in DOMAIN kitchen.rail} : slip5.number = number14) /\ (IF kitchen.onHand[item8] > 0 THEN LET __write19 == [kitchen EXCEPT !.onHand = [kitchen.onHand EXCEPT ![item8] = kitchen.onHand[item8] - 1]] IN LET __write20 == [__write19 EXCEPT !.rail = Append(__write19.rail, [number |-> number14, item |-> item8])] IN IF __write20.onHand[item8] = 0 /\ ~__write20.vanCalled THEN LET __write21 == [__write20 EXCEPT !.vanCalled = TRUE] IN kitchen' = [__write21 EXCEPT !.van_inbox = Append(__write21.van_inbox, [call |-> <<>>])] /\ kitchen_outbox' = Append(kitchen_outbox, [taken |-> [number |-> number14]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED counter ELSE kitchen' = __write20 /\ kitchen_outbox' = Append(kitchen_outbox, [taken |-> [number |-> number14]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED counter ELSE kitchen_outbox' = Append(kitchen_outbox, [eightySixed |-> [number |-> number14, item |-> item8]]) /\ kitchen_inbox' = Tail(kitchen_inbox) /\ UNCHANGED <<kitchen, counter>>)

NoUnacceptedMessage ==
    /\ kitchen.van_outbox = <<>> \/ ENABLED kitchen_van_outbox_takes
    /\ kitchen.van_inbox = <<>> \/ ENABLED kitchen_van_inbox_takes
    /\ kitchen_outbox = <<>> \/ ENABLED kitchen_outbox_takes
    /\ kitchen_inbox = <<>> \/ ENABLED kitchen_inbox_takes

NoStuckMailbox == kitchen.van_outbox /= <<>> \/ kitchen.van_inbox /= <<>> \/ kitchen_outbox /= <<>> \/ kitchen_inbox /= <<>> => ENABLED ((\E item \in menu : order(item)) \/ (\E number \in {1, 2, 3} : pickup(number)) \/ kitchen_unload \/ kitchen_van_receive \/ kitchenSaid \/ kitchen_receive \/ kitchen_van_serveAnother \/ kitchen_van_arrive \/ kitchen_prepare \/ kitchen_call)

kitchen_everySlipIsCalled == \A number \in {1, 2, 3} : []<>~(\E slip2 \in {kitchen.rail[i] : i \in DOMAIN kitchen.rail} : slip2.number = number)

everyBuzzerComesBack == \A number2 \in {1, 2, 3} : []<>(number2 \in {counter.rack[i] : i \in DOMAIN counter.rack})

TypeOK ==
    /\ kitchen.van \in [called: BOOLEAN, stopsMade: Int, position_route: {"serveAnother", "Done"}, position_drive: {"arrive", "Done"}] /\ kitchen.rail \in Seq([number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}]) /\ (IF kitchen.grill.tag = "empty" THEN DOMAIN kitchen.grill = {"tag"} ELSE IF kitchen.grill.tag = "cooking" THEN DOMAIN kitchen.grill = {"tag", "slip"} /\ kitchen.grill.slip \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE) /\ (\A key22 \in DOMAIN kitchen.onHand : key22 \in {"blt", "grilledCheese", "reuben", "hotDog"} /\ kitchen.onHand[key22] \in Int) /\ kitchen.vanCalled \in BOOLEAN /\ (DOMAIN kitchen.van_outbox = 1..Len(kitchen.van_outbox) /\ (\A position23 \in DOMAIN kitchen.van_outbox : IF DOMAIN kitchen.van_outbox[position23] = {"arrived"} THEN kitchen.van_outbox[position23].arrived = <<>> ELSE FALSE)) /\ (DOMAIN kitchen.van_inbox = 1..Len(kitchen.van_inbox) /\ (\A position24 \in DOMAIN kitchen.van_inbox : IF DOMAIN kitchen.van_inbox[position24] = {"call"} THEN kitchen.van_inbox[position24].call = <<>> ELSE FALSE)) /\ kitchen.position \in {"prepare", "call", "Done"}
    /\ counter \in [rack: Seq({1, 2, 3}), toGoWindow: SUBSET [number: {1, 2, 3}, ordered: {"blt", "grilledCheese", "reuben", "hotDog"}, contents: {"blt", "grilledCheese", "reuben", "hotDog"}]]
    /\ DOMAIN kitchen_outbox = 1..Len(kitchen_outbox) /\ (\A position25 \in DOMAIN kitchen_outbox : IF DOMAIN kitchen_outbox[position25] = {"taken"} THEN kitchen_outbox[position25].taken \in [number: {1, 2, 3}] ELSE IF DOMAIN kitchen_outbox[position25] = {"eightySixed"} THEN kitchen_outbox[position25].eightySixed \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE IF DOMAIN kitchen_outbox[position25] = {"ready"} THEN kitchen_outbox[position25].ready \in [number: {1, 2, 3}, ordered: {"blt", "grilledCheese", "reuben", "hotDog"}, made: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE)
    /\ DOMAIN kitchen_inbox = 1..Len(kitchen_inbox) /\ (\A position26 \in DOMAIN kitchen_inbox : IF DOMAIN kitchen_inbox[position26] = {"accept"} THEN kitchen_inbox[position26].accept \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE)
====
