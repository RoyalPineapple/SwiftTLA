---- MODULE Street ----
EXTENDS FiniteSets, Integers, Sequences, TLC

CONSTANTS menu, CustomerIDs

VARIABLES deli, customers, line, atCounter, holders, atWindow

SwiftRemovingKey(d, k) == [x \in DOMAIN d \ {k} |-> d[x]]

deli_menu == menu

vars == <<deli, customers, line, atCounter, holders, atWindow>>

Init ==
    /\ deli = [kitchen |-> [van |-> [called |-> FALSE, stopsMade |-> 0, position_route |-> "serveAnother", position_drive |-> "arrive"], rail |-> <<>>, grill |-> [tag |-> "empty"], onHand |-> LET repeated == 2 IN [key \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> repeated], vanCalled |-> FALSE, van_outbox |-> <<>>, van_inbox |-> <<>>, position |-> "prepare"], counter |-> [rack |-> <<1, 2, 3>>, toGoWindow |-> {}], kitchen_outbox |-> <<>>, kitchen_inbox |-> <<>>]
    /\ customers = <<>>
    /\ line = <<>>
    /\ atCounter = <<>>
    /\ holders = <<>>
    /\ atWindow = <<>>

deli_kitchen_unload ==
    /\ Len(deli.kitchen.van_outbox) > 0
    /\ LET reply == deli.kitchen.van_outbox[0 + 1] IN LET __write == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van_outbox = Tail(deli.kitchen.van_outbox)]] IN LET arrival == reply IN LET __write2 == [__write EXCEPT !.kitchen = [__write.kitchen EXCEPT !.onHand = [item8 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(__write.kitchen.rail, LAMBDA slip3 : slip3.item = item8))]]] IN deli' = [__write2 EXCEPT !.kitchen = [__write2.kitchen EXCEPT !.vanCalled = FALSE]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_unload_defined == Len(deli.kitchen.van_outbox) > 0 => 0 \in 0..Len(deli.kitchen.van_outbox) - 1 /\ (LET reply == deli.kitchen.van_outbox[0 + 1] IN deli.kitchen.van_outbox /= <<>>)

deli_kitchen_van_receive ==
    /\ Len(deli.kitchen.van_inbox) > 0
    /\ LET message == deli.kitchen.van_inbox[0 + 1] IN LET __write3 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van_inbox = Tail(deli.kitchen.van_inbox)]] IN ~__write3.kitchen.van.called /\ (LET __write4 == [__write3 EXCEPT !.kitchen = [__write3.kitchen EXCEPT !.van = [__write3.kitchen.van EXCEPT !.called = TRUE]]] IN deli' = [__write4 EXCEPT !.kitchen = [__write4.kitchen EXCEPT !.van = [__write4.kitchen.van EXCEPT !.stopsMade = 0]]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>)

deli_kitchen_van_receive_defined == Len(deli.kitchen.van_inbox) > 0 => 0 \in 0..Len(deli.kitchen.van_inbox) - 1 /\ (LET message == deli.kitchen.van_inbox[0 + 1] IN deli.kitchen.van_inbox /= <<>>)

deli_kitchenSaid ==
    /\ Len(deli.kitchen_outbox) > 0
    /\ LET reply2 == deli.kitchen_outbox[0 + 1] IN LET __write5 == [deli EXCEPT !.kitchen_outbox = Tail(deli.kitchen_outbox)] IN LET call == reply2 IN IF DOMAIN call = {"taken"} THEN LET number7 == call.taken.number IN LET number8 == number7 IN LET output3 == [buzzer |-> [number |-> number8]] IN LET number9 == output3.buzzer.number IN LET output6 == [buzzer |-> [number |-> number9]] IN LET number15 == output6.buzzer.number IN IF ~Len(atCounter) = 0 THEN LET copyKey5 == atCounter[0 + 1] IN IF ~copyKey5 \notin DOMAIN customers THEN LET number16 == number15 IN LET __write6 == copyKey5 :> [customers[copyKey5] EXCEPT !.visit = "waiting"] @@ customers IN deli' = __write5 /\ customers' = copyKey5 :> [__write6[copyKey5] EXCEPT !.inHand = <<number16>>] @@ __write6 /\ atCounter' = <<>> /\ holders' = Append(holders, [number |-> number15, id |-> atCounter[0 + 1]]) /\ UNCHANGED <<line, atWindow>> ELSE deli' = __write5 /\ atCounter' = <<>> /\ holders' = Append(holders, [number |-> number15, id |-> atCounter[0 + 1]]) /\ UNCHANGED <<customers, line, atWindow>> ELSE deli' = __write5 /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE IF DOMAIN call = {"eightySixed"} THEN LET number10 == call.eightySixed.number IN LET item9 == call.eightySixed.item IN LET number11 == number10 IN LET item10 == item9 IN LET output4 == [eightySixed |-> [item |-> item10]] IN LET item11 == output4.eightySixed.item IN LET output7 == [eightySixed |-> [item |-> item11]] IN LET item12 == output7.eightySixed.item IN IF ~Len(atCounter) = 0 THEN LET copyKey6 == atCounter[0 + 1] IN IF ~copyKey6 \notin DOMAIN customers THEN deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.rack = SubSeq(__write5.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write5.counter.rack, 0 + 1, Len(__write5.counter.rack))]] /\ customers' = copyKey6 :> [customers[copyKey6] EXCEPT !.visit = "done"] @@ customers /\ atCounter' = <<>> /\ UNCHANGED <<line, holders, atWindow>> ELSE deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.rack = SubSeq(__write5.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write5.counter.rack, 0 + 1, Len(__write5.counter.rack))]] /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.rack = SubSeq(__write5.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write5.counter.rack, 0 + 1, Len(__write5.counter.rack))]] /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE LET number12 == call.ready.number IN LET ordered == call.ready.ordered IN LET made == call.ready.made IN LET number13 == number12 IN LET ordered2 == ordered IN LET made2 == made IN LET output5 == [ready |-> [number |-> number13]] IN LET number14 == output5.ready.number IN LET output8 == [ready |-> [number |-> number14]] IN LET number17 == output8.ready.number IN LET holder5 == SelectSeq(holders, LAMBDA holder4 : holder4.number = number17) IN IF ~Len(holder5) = 0 THEN LET copyKey7 == holder5[0 + 1].id IN IF ~copyKey7 \notin DOMAIN customers THEN LET __write7 == copyKey7 :> [customers[copyKey7] EXCEPT !.visit = "buzzed"] @@ customers IN deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.toGoWindow = __write5.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ customers' = copyKey7 :> [__write7[copyKey7] EXCEPT !.daydream = __write7[copyKey7].attention] @@ __write7 /\ UNCHANGED <<line, atCounter, holders, atWindow>> ELSE deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.toGoWindow = __write5.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write5 EXCEPT !.counter = [__write5.counter EXCEPT !.toGoWindow = __write5.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchenSaid_defined == Len(deli.kitchen_outbox) > 0 => 0 \in 0..Len(deli.kitchen_outbox) - 1 /\ (LET reply2 == deli.kitchen_outbox[0 + 1] IN deli.kitchen_outbox /= <<>> /\ (LET __write5 == [deli EXCEPT !.kitchen_outbox = Tail(deli.kitchen_outbox)] IN LET call == reply2 IN IF DOMAIN call = {"taken"} THEN DOMAIN call = {"taken"} /\ (LET number7 == call.taken.number IN LET number8 == number7 IN LET output3 == [buzzer |-> [number |-> number8]] IN DOMAIN output3 = {"buzzer"} /\ (LET number9 == output3.buzzer.number IN LET output6 == [buzzer |-> [number |-> number9]] IN DOMAIN output6 = {"buzzer"} /\ (LET number15 == output6.buzzer.number IN ~Len(atCounter) = 0 => 0 \in 0..Len(atCounter) - 1 /\ (LET copyKey5 == atCounter[0 + 1] IN IF ~copyKey5 \notin DOMAIN customers THEN LET number16 == number15 IN copyKey5 \in DOMAIN customers /\ (LET __write6 == copyKey5 :> [customers[copyKey5] EXCEPT !.visit = "waiting"] @@ customers IN copyKey5 \in DOMAIN __write6 /\ 0 \in 0..Len(atCounter) - 1) ELSE 0 \in 0..Len(atCounter) - 1)))) ELSE IF DOMAIN call = {"eightySixed"} THEN DOMAIN call = {"eightySixed"} /\ (LET number10 == call.eightySixed.number IN DOMAIN call = {"eightySixed"} /\ (LET item9 == call.eightySixed.item IN LET number11 == number10 IN LET item10 == item9 IN 0 \in 0..Len(__write5.counter.rack) /\ (LET output4 == [eightySixed |-> [item |-> item10]] IN DOMAIN output4 = {"eightySixed"} /\ (LET item11 == output4.eightySixed.item IN LET output7 == [eightySixed |-> [item |-> item11]] IN DOMAIN output7 = {"eightySixed"} /\ (LET item12 == output7.eightySixed.item IN ~Len(atCounter) = 0 => 0 \in 0..Len(atCounter) - 1 /\ (LET copyKey6 == atCounter[0 + 1] IN ~copyKey6 \notin DOMAIN customers => copyKey6 \in DOMAIN customers)))))) ELSE DOMAIN call = {"ready"} /\ (LET number12 == call.ready.number IN DOMAIN call = {"ready"} /\ (LET ordered == call.ready.ordered IN DOMAIN call = {"ready"} /\ (LET made == call.ready.made IN LET number13 == number12 IN LET ordered2 == ordered IN LET made2 == made IN LET output5 == [ready |-> [number |-> number13]] IN DOMAIN output5 = {"ready"} /\ (LET number14 == output5.ready.number IN LET output8 == [ready |-> [number |-> number14]] IN DOMAIN output8 = {"ready"} /\ (LET number17 == output8.ready.number IN LET holder5 == SelectSeq(holders, LAMBDA holder4 : holder4.number = number17) IN ~Len(holder5) = 0 => 0 \in 0..Len(holder5) - 1 /\ (LET copyKey7 == holder5[0 + 1].id IN ~copyKey7 \notin DOMAIN customers => copyKey7 \in DOMAIN customers /\ (LET __write7 == copyKey7 :> [customers[copyKey7] EXCEPT !.visit = "buzzed"] @@ customers IN copyKey7 \in DOMAIN __write7 /\ copyKey7 \in DOMAIN __write7)))))))))

deli_kitchen_receive ==
    /\ Len(deli.kitchen_outbox) = 0 \/ Len(deli.kitchen_outbox) + 1 <= 5
    /\ Len(deli.kitchen.van_inbox) = 0 \/ Len(deli.kitchen.van_inbox) + 1 <= 1
    /\ Len(deli.kitchen_inbox) > 0
    /\ LET message2 == deli.kitchen_inbox[0 + 1] IN LET __write8 == [deli EXCEPT !.kitchen_inbox = Tail(deli.kitchen_inbox)] IN LET number18 == message2.accept.number IN LET item13 == message2.accept.item IN ~(\E slip4 \in {__write8.kitchen.rail[i] : i \in DOMAIN __write8.kitchen.rail} : slip4.number = number18) /\ (IF __write8.kitchen.onHand[item13] > 0 THEN LET __write9 == [__write8 EXCEPT !.kitchen = [__write8.kitchen EXCEPT !.onHand = [__write8.kitchen.onHand EXCEPT ![item13] = __write8.kitchen.onHand[item13] - 1]]] IN LET __write10 == [__write9 EXCEPT !.kitchen = [__write9.kitchen EXCEPT !.rail = Append(__write9.kitchen.rail, [number |-> number18, item |-> item13])]] IN IF __write10.kitchen.onHand[item13] = 0 /\ ~__write10.kitchen.vanCalled THEN LET __write11 == [__write10 EXCEPT !.kitchen = [__write10.kitchen EXCEPT !.vanCalled = TRUE]] IN LET __write12 == [__write11 EXCEPT !.kitchen = [__write11.kitchen EXCEPT !.van_inbox = Append(__write11.kitchen.van_inbox, [call |-> <<>>])]] IN deli' = [__write12 EXCEPT !.kitchen_outbox = Append(__write12.kitchen_outbox, [taken |-> [number |-> number18]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write10 EXCEPT !.kitchen_outbox = Append(__write10.kitchen_outbox, [taken |-> [number |-> number18]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write8 EXCEPT !.kitchen_outbox = Append(__write8.kitchen_outbox, [eightySixed |-> [number |-> number18, item |-> item13]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>)

deli_kitchen_receive_defined == Len(deli.kitchen_outbox) = 0 \/ Len(deli.kitchen_outbox) + 1 <= 5 => (Len(deli.kitchen.van_inbox) = 0 \/ Len(deli.kitchen.van_inbox) + 1 <= 1 => (Len(deli.kitchen_inbox) > 0 => 0 \in 0..Len(deli.kitchen_inbox) - 1 /\ (LET message2 == deli.kitchen_inbox[0 + 1] IN deli.kitchen_inbox /= <<>> /\ (LET __write8 == [deli EXCEPT !.kitchen_inbox = Tail(deli.kitchen_inbox)] IN DOMAIN message2 = {"accept"} /\ (LET number18 == message2.accept.number IN DOMAIN message2 = {"accept"} /\ (LET item13 == message2.accept.item IN ~(\E slip4 \in {__write8.kitchen.rail[i] : i \in DOMAIN __write8.kitchen.rail} : slip4.number = number18) => item13 \in DOMAIN __write8.kitchen.onHand /\ (__write8.kitchen.onHand[item13] > 0 => item13 \in DOMAIN __write8.kitchen.onHand /\ item13 \in DOMAIN __write8.kitchen.onHand /\ (LET __write9 == [__write8 EXCEPT !.kitchen = [__write8.kitchen EXCEPT !.onHand = [__write8.kitchen.onHand EXCEPT ![item13] = __write8.kitchen.onHand[item13] - 1]]] IN LET __write10 == [__write9 EXCEPT !.kitchen = [__write9.kitchen EXCEPT !.rail = Append(__write9.kitchen.rail, [number |-> number18, item |-> item13])]] IN item13 \in DOMAIN __write10.kitchen.onHand))))))))

deli_kitchen_van_serveAnother ==
    /\ deli.kitchen.van.position_route = "serveAnother"
    /\ deli.kitchen.van.called /\ deli.kitchen.van.stopsMade < 2
    /\ LET __write13 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van = [deli.kitchen.van EXCEPT !.stopsMade = deli.kitchen.van.stopsMade + 1]]] IN deli' = [__write13 EXCEPT !.kitchen = [__write13.kitchen EXCEPT !.van = [__write13.kitchen.van EXCEPT !.position_route = "serveAnother"]]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_van_arrive ==
    /\ Len(deli.kitchen.van_outbox) = 0 \/ Len(deli.kitchen.van_outbox) + 1 <= 1
    /\ deli.kitchen.van.position_drive = "arrive"
    /\ deli.kitchen.van.called /\ deli.kitchen.van.stopsMade >= 1
    /\ LET __write14 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van = [deli.kitchen.van EXCEPT !.called = FALSE]]] IN LET __write15 == [__write14 EXCEPT !.kitchen = [__write14.kitchen EXCEPT !.van_outbox = Append(__write14.kitchen.van_outbox, [arrived |-> <<>>])]] IN deli' = [__write15 EXCEPT !.kitchen = [__write15.kitchen EXCEPT !.van = [__write15.kitchen.van EXCEPT !.position_drive = "arrive"]]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_prepare ==
    /\ deli.kitchen.position = "prepare"
    /\ ~Len(deli.kitchen.rail) = 0
    /\ LET __write16 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.grill = [tag |-> "cooking", slip |-> deli.kitchen.rail[0 + 1]]]] IN deli' = [__write16 EXCEPT !.kitchen = [__write16.kitchen EXCEPT !.position = "call"]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_prepare_defined == deli.kitchen.position = "prepare" => (~Len(deli.kitchen.rail) = 0 => 0 \in 0..Len(deli.kitchen.rail) - 1)

deli_kitchen_call ==
    /\ Len(deli.kitchen_outbox) = 0 \/ Len(deli.kitchen_outbox) + 1 <= 5
    /\ deli.kitchen.position = "call"
    /\ IF deli.kitchen.grill.tag = "cooking" THEN LET slip5 == deli.kitchen.grill.slip IN LET __write17 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.rail = SelectSeq(deli.kitchen.rail, LAMBDA other2 : other2.number /= slip5.number)]] IN LET __write18 == [__write17 EXCEPT !.kitchen_outbox = Append(__write17.kitchen_outbox, [ready |-> [number |-> slip5.number, ordered |-> slip5.item, made |-> slip5.item]])] IN LET __write19 == [__write18 EXCEPT !.kitchen = [__write18.kitchen EXCEPT !.grill = [tag |-> "empty"]]] IN deli' = [__write19 EXCEPT !.kitchen = [__write19.kitchen EXCEPT !.position = "prepare"]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.position = "prepare"]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_call_defined == Len(deli.kitchen_outbox) = 0 \/ Len(deli.kitchen_outbox) + 1 <= 5 => (deli.kitchen.position = "call" => (deli.kitchen.grill.tag = "cooking" => deli.kitchen.grill.tag = "cooking"))

customers_collect(copyID) ==
    /\ copyID \in DOMAIN customers
    /\ LET id == copyID IN customers[id].position_visitTheDeli = "collect" /\ (IF customers[id].visit = "done" THEN TRUE ELSE customers[id].visit = "buzzed" /\ customers[id].daydream = 0) /\ (IF customers[id].visit = "buzzed" /\ ~Len(customers[id].inHand) = 0 THEN LET __write20 == id :> [customers[id] EXCEPT !.visit = "atWindow"] @@ customers IN LET output9 == [pickup |-> [number |-> __write20[id].inHand[0 + 1]]] IN LET id2 == id IN LET number19 == output9.pickup.number IN customers' = id :> [__write20[id] EXCEPT !.position_visitTheDeli = "leave"] @@ __write20 /\ atWindow' = Append(atWindow, number19) /\ UNCHANGED <<deli, line, atCounter, holders>> ELSE customers' = id :> [customers[id] EXCEPT !.position_visitTheDeli = "leave"] @@ customers /\ UNCHANGED <<deli, line, atCounter, holders, atWindow>>)

customers_collect_defined == \A copyID \in CustomerIDs : copyID \in DOMAIN customers => (LET id == copyID IN id \in DOMAIN customers /\ (customers[id].position_visitTheDeli = "collect" => id \in DOMAIN customers /\ (customers[id].visit = "done" \/ (id \in DOMAIN customers /\ (customers[id].visit = "buzzed" => id \in DOMAIN customers))) /\ ((IF customers[id].visit = "done" THEN TRUE ELSE customers[id].visit = "buzzed" /\ customers[id].daydream = 0) => id \in DOMAIN customers /\ (customers[id].visit = "buzzed" => id \in DOMAIN customers) /\ (IF customers[id].visit = "buzzed" /\ ~Len(customers[id].inHand) = 0 THEN id \in DOMAIN customers /\ (LET __write20 == id :> [customers[id] EXCEPT !.visit = "atWindow"] @@ customers IN id \in DOMAIN __write20 /\ 0 \in 0..Len(__write20[id].inHand) - 1 /\ (LET output9 == [pickup |-> [number |-> __write20[id].inHand[0 + 1]]] IN LET id2 == id IN id \in DOMAIN __write20 /\ DOMAIN output9 = {"pickup"})) ELSE id \in DOMAIN customers))))

customers_leave(copyID) ==
    /\ copyID \in DOMAIN customers
    /\ LET id == copyID IN customers[id].position_visitTheDeli = "leave" /\ customers[id].visit = "done" /\ (LET output10 == [leave |-> <<>>] IN LET id3 == id IN LET __write21 == id :> [customers[id] EXCEPT !.position_visitTheDeli = "Done"] @@ customers IN LET copyKey8 == id3 IN customers' = SwiftRemovingKey(__write21, copyKey8) /\ UNCHANGED <<deli, line, atCounter, holders, atWindow>>)

customers_leave_defined == \A copyID \in CustomerIDs : copyID \in DOMAIN customers => (LET id == copyID IN id \in DOMAIN customers /\ (customers[id].position_visitTheDeli = "leave" => id \in DOMAIN customers /\ (customers[id].visit = "done" => (LET output10 == [leave |-> <<>>] IN LET id3 == id IN id \in DOMAIN customers))))

customers_lookUp(copyID) ==
    /\ copyID \in DOMAIN customers
    /\ LET id == copyID IN customers[id].position_mind = "lookUp" /\ (customers[id].visit = "buzzed" /\ customers[id].daydream > 0) /\ (LET __write22 == id :> [customers[id] EXCEPT !.daydream = customers[id].daydream - 1] @@ customers IN customers' = id :> [__write22[id] EXCEPT !.position_mind = "lookUp"] @@ __write22 /\ UNCHANGED <<deli, line, atCounter, holders, atWindow>>)

customers_lookUp_defined == \A copyID \in CustomerIDs : copyID \in DOMAIN customers => (LET id == copyID IN id \in DOMAIN customers /\ (customers[id].position_mind = "lookUp" => id \in DOMAIN customers /\ (customers[id].visit = "buzzed" => id \in DOMAIN customers) /\ (customers[id].visit = "buzzed" /\ customers[id].daydream > 0 => id \in DOMAIN customers /\ id \in DOMAIN customers /\ (LET __write22 == id :> [customers[id] EXCEPT !.daydream = customers[id].daydream - 1] @@ customers IN id \in DOMAIN __write22))))

walkIn(id, wants, attention) ==
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)
    /\ \A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)
    /\ id \notin DOMAIN customers
    /\ LET copyKey == id IN LET __write23 == copyKey :> [visit |-> "outside", wants |-> {}, attention |-> 0, inHand |-> <<>>, daydream |-> 0, ate |-> {}, position_visitTheDeli |-> "collect", position_mind |-> "lookUp"] @@ customers IN LET copyKey2 == id IN IF ~copyKey2 \notin DOMAIN __write23 THEN LET item2 == wants IN LET turns == attention IN LET __write24 == copyKey2 :> [__write23[copyKey2] EXCEPT !.visit = "inLine"] @@ __write23 IN LET __write25 == copyKey2 :> [__write24[copyKey2] EXCEPT !.wants = {item2}] @@ __write24 IN customers' = copyKey2 :> [__write25[copyKey2] EXCEPT !.attention = turns] @@ __write25 /\ line' = Append(line, [id |-> id, wants |-> wants]) /\ UNCHANGED <<deli, atCounter, holders, atWindow>> ELSE customers' = __write23 /\ line' = Append(line, [id |-> id, wants |-> wants]) /\ UNCHANGED <<deli, atCounter, holders, atWindow>>

walkIn_defined == \A id \in CustomerIDs : \A wants \in menu : \A attention \in 0..1 : (\A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)) => ((\A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)) => ((\A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)) => (id \notin DOMAIN customers => (LET copyKey == id IN LET __write23 == copyKey :> [visit |-> "outside", wants |-> {}, attention |-> 0, inHand |-> <<>>, daydream |-> 0, ate |-> {}, position_visitTheDeli |-> "collect", position_mind |-> "lookUp"] @@ customers IN LET copyKey2 == id IN ~copyKey2 \notin DOMAIN __write23 => (LET item2 == wants IN LET turns == attention IN copyKey2 \in DOMAIN __write23 /\ (LET __write24 == copyKey2 :> [__write23[copyKey2] EXCEPT !.visit = "inLine"] @@ __write23 IN copyKey2 \in DOMAIN __write24 /\ (LET __write25 == copyKey2 :> [__write24[copyKey2] EXCEPT !.wants = {item2}] @@ __write24 IN copyKey2 \in DOMAIN __write25)))))))

nextPlease ==
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)
    /\ \A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)
    /\ Len(deli.kitchen_inbox) = 0 \/ Len(deli.kitchen_inbox) + 1 <= 5
    /\ Len(atCounter) = 0 /\ ~Len(line) = 0
    /\ LET next == line[0 + 1] IN LET item3 == next.wants IN LET item4 == item3 IN ~Len(deli.counter.rack) = 0 /\ (LET number2 == deli.counter.rack[0 + 1] IN LET __write26 == [deli EXCEPT !.counter = [deli.counter EXCEPT !.rack = SubSeq(deli.counter.rack, 1, 0) \o SubSeq(deli.counter.rack, 0 + 2, Len(deli.counter.rack))]] IN LET copyKey3 == next.id IN IF ~copyKey3 \notin DOMAIN customers THEN deli' = [__write26 EXCEPT !.kitchen_inbox = Append(__write26.kitchen_inbox, [accept |-> [number |-> number2, item |-> item4]])] /\ customers' = copyKey3 :> [customers[copyKey3] EXCEPT !.visit = "atCounter"] @@ customers /\ line' = SubSeq(line, 1, 0) \o SubSeq(line, 0 + 2, Len(line)) /\ atCounter' = <<next.id>> /\ UNCHANGED <<holders, atWindow>> ELSE deli' = [__write26 EXCEPT !.kitchen_inbox = Append(__write26.kitchen_inbox, [accept |-> [number |-> number2, item |-> item4]])] /\ line' = SubSeq(line, 1, 0) \o SubSeq(line, 0 + 2, Len(line)) /\ atCounter' = <<next.id>> /\ UNCHANGED <<customers, holders, atWindow>>)

nextPlease_defined == (\A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)) => ((\A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)) => ((\A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)) => (Len(deli.kitchen_inbox) = 0 \/ Len(deli.kitchen_inbox) + 1 <= 5 => (Len(atCounter) = 0 /\ ~Len(line) = 0 => 0 \in 0..Len(line) - 1 /\ (LET next == line[0 + 1] IN LET item3 == next.wants IN LET item4 == item3 IN ~Len(deli.counter.rack) = 0 => 0 \in 0..Len(deli.counter.rack) - 1 /\ (LET number2 == deli.counter.rack[0 + 1] IN 0 \in 0..Len(deli.counter.rack) - 1 /\ (LET __write26 == [deli EXCEPT !.counter = [deli.counter EXCEPT !.rack = SubSeq(deli.counter.rack, 1, 0) \o SubSeq(deli.counter.rack, 0 + 2, Len(deli.counter.rack))]] IN 0 \in 0..Len(line) - 1 /\ (LET copyKey3 == next.id IN ~copyKey3 \notin DOMAIN customers => copyKey3 \in DOMAIN customers))))))))

handOver ==
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)
    /\ \A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)
    /\ \A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)
    /\ ~Len(atWindow) = 0
    /\ LET number3 == atWindow[0 + 1] IN LET number4 == number3 IN (\E bag2 \in deli.counter.toGoWindow : bag2.number = number4) /\ (LET bag3 == CHOOSE bag4 \in deli.counter.toGoWindow : bag4.number = number4 IN LET __write27 == [deli EXCEPT !.counter = [deli.counter EXCEPT !.toGoWindow = deli.counter.toGoWindow \ {bag3}]] IN LET output == [sandwich |-> [number |-> number4, item |-> bag3.contents]] IN LET number5 == output.sandwich.number IN LET item5 == output.sandwich.item IN LET output2 == [sandwich |-> [number |-> number5, item |-> item5]] IN LET number6 == output2.sandwich.number IN LET item6 == output2.sandwich.item IN LET holder2 == SelectSeq(holders, LAMBDA holder : holder.number = number6) IN IF ~Len(holder2) = 0 THEN LET copyKey4 == holder2[0 + 1].id IN IF ~copyKey4 \notin DOMAIN customers THEN LET item7 == item6 IN LET __write28 == copyKey4 :> [customers[copyKey4] EXCEPT !.visit = "done"] @@ customers IN LET __write29 == copyKey4 :> [__write28[copyKey4] EXCEPT !.inHand = <<>>] @@ __write28 IN deli' = [__write27 EXCEPT !.counter = [__write27.counter EXCEPT !.rack = SubSeq(__write27.counter.rack, 1, 0) \o <<number4>> \o SubSeq(__write27.counter.rack, 0 + 1, Len(__write27.counter.rack))]] /\ customers' = copyKey4 :> [__write29[copyKey4] EXCEPT !.ate = {item7}] @@ __write29 /\ holders' = SelectSeq(holders, LAMBDA holder3 : holder3.number /= number6) /\ atWindow' = SubSeq(atWindow, 1, 0) \o SubSeq(atWindow, 0 + 2, Len(atWindow)) /\ UNCHANGED <<line, atCounter>> ELSE deli' = [__write27 EXCEPT !.counter = [__write27.counter EXCEPT !.rack = SubSeq(__write27.counter.rack, 1, 0) \o <<number4>> \o SubSeq(__write27.counter.rack, 0 + 1, Len(__write27.counter.rack))]] /\ holders' = SelectSeq(holders, LAMBDA holder3 : holder3.number /= number6) /\ atWindow' = SubSeq(atWindow, 1, 0) \o SubSeq(atWindow, 0 + 2, Len(atWindow)) /\ UNCHANGED <<customers, line, atCounter>> ELSE deli' = [__write27 EXCEPT !.counter = [__write27.counter EXCEPT !.rack = SubSeq(__write27.counter.rack, 1, 0) \o <<number4>> \o SubSeq(__write27.counter.rack, 0 + 1, Len(__write27.counter.rack))]] /\ holders' = SelectSeq(holders, LAMBDA holder3 : holder3.number /= number6) /\ atWindow' = SubSeq(atWindow, 1, 0) \o SubSeq(atWindow, 0 + 2, Len(atWindow)) /\ UNCHANGED <<customers, line, atCounter>>)

handOver_defined == (\A worker \in DOMAIN customers : ~ENABLED (customers_collect(worker) /\ ~UNCHANGED vars)) => ((\A worker \in DOMAIN customers : ~ENABLED (customers_leave(worker) /\ ~UNCHANGED vars)) => ((\A worker2 \in DOMAIN customers : ~ENABLED (customers_lookUp(worker2) /\ ~UNCHANGED vars)) => (~Len(atWindow) = 0 => 0 \in 0..Len(atWindow) - 1 /\ (LET number3 == atWindow[0 + 1] IN LET number4 == number3 IN (\E bag2 \in deli.counter.toGoWindow : bag2.number = number4) => Cardinality({bag4 \in deli.counter.toGoWindow : bag4.number = number4}) = 1 /\ (LET bag3 == CHOOSE bag4 \in deli.counter.toGoWindow : bag4.number = number4 IN LET __write27 == [deli EXCEPT !.counter = [deli.counter EXCEPT !.toGoWindow = deli.counter.toGoWindow \ {bag3}]] IN 0 \in 0..Len(__write27.counter.rack) /\ (LET output == [sandwich |-> [number |-> number4, item |-> bag3.contents]] IN DOMAIN output = {"sandwich"} /\ (LET number5 == output.sandwich.number IN DOMAIN output = {"sandwich"} /\ (LET item5 == output.sandwich.item IN LET output2 == [sandwich |-> [number |-> number5, item |-> item5]] IN DOMAIN output2 = {"sandwich"} /\ (LET number6 == output2.sandwich.number IN DOMAIN output2 = {"sandwich"} /\ (LET item6 == output2.sandwich.item IN LET holder2 == SelectSeq(holders, LAMBDA holder : holder.number = number6) IN IF ~Len(holder2) = 0 THEN 0 \in 0..Len(holder2) - 1 /\ (LET copyKey4 == holder2[0 + 1].id IN IF ~copyKey4 \notin DOMAIN customers THEN LET item7 == item6 IN copyKey4 \in DOMAIN customers /\ (LET __write28 == copyKey4 :> [customers[copyKey4] EXCEPT !.visit = "done"] @@ customers IN copyKey4 \in DOMAIN __write28 /\ (LET __write29 == copyKey4 :> [__write28[copyKey4] EXCEPT !.inHand = <<>>] @@ __write28 IN copyKey4 \in DOMAIN __write29 /\ 0 \in 0..Len(atWindow) - 1)) ELSE 0 \in 0..Len(atWindow) - 1) ELSE 0 \in 0..Len(atWindow) - 1))))))))))

Terminating ==
    /\ deli.kitchen.van.position_route = "Done"
    /\ deli.kitchen.van.position_drive = "Done"
    /\ deli.kitchen.position = "Done"
    /\ \A id \in DOMAIN customers : customers[id].position_visitTheDeli = "Done"
    /\ \A id \in DOMAIN customers : customers[id].position_mind = "Done"
    /\ ~ENABLED (\E id \in CustomerIDs : \E wants \in menu : \E attention \in 0..1 : walkIn(id, wants, attention))
    /\ ~ENABLED nextPlease
    /\ ~ENABLED handOver
    /\ ~ENABLED deli_kitchen_unload
    /\ ~ENABLED deli_kitchen_van_receive
    /\ ~ENABLED deli_kitchenSaid
    /\ ~ENABLED deli_kitchen_receive
    /\ ~ENABLED deli_kitchen_van_serveAnother
    /\ ~ENABLED deli_kitchen_van_arrive
    /\ ~ENABLED deli_kitchen_prepare
    /\ ~ENABLED deli_kitchen_call
    /\ ~ENABLED (\E copyID \in CustomerIDs : customers_collect(copyID))
    /\ ~ENABLED (\E copyID \in CustomerIDs : customers_leave(copyID))
    /\ ~ENABLED (\E copyID \in CustomerIDs : customers_lookUp(copyID))
    /\ UNCHANGED vars

Next ==
    \/ \E id \in CustomerIDs : \E wants \in menu : \E attention \in 0..1 : walkIn(id, wants, attention)
    \/ nextPlease
    \/ handOver
    \/ deli_kitchen_unload
    \/ deli_kitchen_van_receive
    \/ deli_kitchenSaid
    \/ deli_kitchen_receive
    \/ deli_kitchen_van_serveAnother
    \/ deli_kitchen_van_arrive
    \/ deli_kitchen_prepare
    \/ deli_kitchen_call
    \/ \E copyID \in CustomerIDs : customers_collect(copyID)
    \/ \E copyID \in CustomerIDs : customers_leave(copyID)
    \/ \E copyID \in CustomerIDs : customers_lookUp(copyID)
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(nextPlease) /\ SF_vars(handOver) /\ WF_vars(deli_kitchen_unload) /\ WF_vars(deli_kitchen_van_receive) /\ WF_vars(deli_kitchenSaid) /\ WF_vars(deli_kitchen_receive) /\ WF_vars(deli_kitchen_van_serveAnother) /\ WF_vars(deli_kitchen_van_arrive) /\ WF_vars(deli_kitchen_prepare \/ deli_kitchen_call) /\ (\A copyID \in CustomerIDs : WF_vars(customers_collect(copyID) \/ customers_leave(copyID))) /\ (\A copyID \in CustomerIDs : WF_vars(customers_lookUp(copyID)))

deli_kitchen_firstInFirstOut_defined == deli.kitchen.grill = [tag |-> "empty"] \/ 0 \in 0..Len(deli.kitchen.rail) - 1

deli_kitchen_firstInFirstOut == IF deli.kitchen.grill = [tag |-> "empty"] THEN TRUE ELSE deli.kitchen.grill = [tag |-> "cooking", slip |-> deli.kitchen.rail[0 + 1]]

deli_kitchen_neverOversold_defined == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : item \in DOMAIN deli.kitchen.onHand /\ (deli.kitchen.onHand[item] >= 0 => item \in DOMAIN deli.kitchen.onHand)

deli_kitchen_neverOversold == \A item \in {"blt", "grilledCheese", "reuben", "hotDog"} : deli.kitchen.onHand[item] >= 0 /\ deli.kitchen.onHand[item] + Len(SelectSeq(deli.kitchen.rail, LAMBDA slip : slip.item = item)) <= 2

deli_kitchen_NoQueueOverfill == Len(deli.kitchen.van_outbox) <= 1 /\ Len(deli.kitchen.van_inbox) <= 1

deli_rightSandwich == \A bag \in deli.counter.toGoWindow : bag.contents = bag.ordered

deli_noBuzzerTwice == \A number \in {1, 2, 3} : Len(SelectSeq(deli.counter.rack, LAMBDA other : other = number)) <= 1

deli_NoQueueOverfill == Len(deli.kitchen_outbox) <= 5 /\ Len(deli.kitchen_inbox) <= 5

customers_leftHungry_defined == \A id \in DOMAIN customers : id \in DOMAIN customers /\ (customers[id].visit = "done" => id \in DOMAIN customers)

customers_leftHungry == \E id \in DOMAIN customers : customers[id].visit = "done" /\ customers[id].ate = {}

customers_leftHungry_unreached == ~customers_leftHungry

customers_gotWhatTheyAskedFor_defined == \A id \in DOMAIN customers : id \in DOMAIN customers /\ id \in DOMAIN customers

customers_gotWhatTheyAskedFor == \A id \in DOMAIN customers : customers[id].ate \subseteq customers[id].wants

deli_kitchen_van_outbox_takes ==
    /\ Len(deli.kitchen.van_outbox) > 0
    /\ LET reply == deli.kitchen.van_outbox[0 + 1] IN LET __write30 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van_outbox = Tail(deli.kitchen.van_outbox)]] IN LET arrival == reply IN LET __write31 == [__write30 EXCEPT !.kitchen = [__write30.kitchen EXCEPT !.onHand = [item8 \in {"blt", "grilledCheese", "reuben", "hotDog"} |-> 2 - Len(SelectSeq(__write30.kitchen.rail, LAMBDA slip3 : slip3.item = item8))]]] IN deli' = [__write31 EXCEPT !.kitchen = [__write31.kitchen EXCEPT !.vanCalled = FALSE]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_van_inbox_takes ==
    /\ Len(deli.kitchen.van_inbox) > 0
    /\ LET message == deli.kitchen.van_inbox[0 + 1] IN LET __write32 == [deli EXCEPT !.kitchen = [deli.kitchen EXCEPT !.van_inbox = Tail(deli.kitchen.van_inbox)]] IN ~__write32.kitchen.van.called /\ (LET __write33 == [__write32 EXCEPT !.kitchen = [__write32.kitchen EXCEPT !.van = [__write32.kitchen.van EXCEPT !.called = TRUE]]] IN deli' = [__write33 EXCEPT !.kitchen = [__write33.kitchen EXCEPT !.van = [__write33.kitchen.van EXCEPT !.stopsMade = 0]]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>)

deli_kitchen_outbox_takes ==
    /\ Len(deli.kitchen_outbox) > 0
    /\ LET reply2 == deli.kitchen_outbox[0 + 1] IN LET __write34 == [deli EXCEPT !.kitchen_outbox = Tail(deli.kitchen_outbox)] IN LET call == reply2 IN IF DOMAIN call = {"taken"} THEN LET number7 == call.taken.number IN LET number8 == number7 IN LET output3 == [buzzer |-> [number |-> number8]] IN LET number9 == output3.buzzer.number IN LET output6 == [buzzer |-> [number |-> number9]] IN LET number15 == output6.buzzer.number IN IF ~Len(atCounter) = 0 THEN LET copyKey5 == atCounter[0 + 1] IN IF ~copyKey5 \notin DOMAIN customers THEN LET number16 == number15 IN LET __write35 == copyKey5 :> [customers[copyKey5] EXCEPT !.visit = "waiting"] @@ customers IN deli' = __write34 /\ customers' = copyKey5 :> [__write35[copyKey5] EXCEPT !.inHand = <<number16>>] @@ __write35 /\ atCounter' = <<>> /\ holders' = Append(holders, [number |-> number15, id |-> atCounter[0 + 1]]) /\ UNCHANGED <<line, atWindow>> ELSE deli' = __write34 /\ atCounter' = <<>> /\ holders' = Append(holders, [number |-> number15, id |-> atCounter[0 + 1]]) /\ UNCHANGED <<customers, line, atWindow>> ELSE deli' = __write34 /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE IF DOMAIN call = {"eightySixed"} THEN LET number10 == call.eightySixed.number IN LET item9 == call.eightySixed.item IN LET number11 == number10 IN LET item10 == item9 IN LET output4 == [eightySixed |-> [item |-> item10]] IN LET item11 == output4.eightySixed.item IN LET output7 == [eightySixed |-> [item |-> item11]] IN LET item12 == output7.eightySixed.item IN IF ~Len(atCounter) = 0 THEN LET copyKey6 == atCounter[0 + 1] IN IF ~copyKey6 \notin DOMAIN customers THEN deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.rack = SubSeq(__write34.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write34.counter.rack, 0 + 1, Len(__write34.counter.rack))]] /\ customers' = copyKey6 :> [customers[copyKey6] EXCEPT !.visit = "done"] @@ customers /\ atCounter' = <<>> /\ UNCHANGED <<line, holders, atWindow>> ELSE deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.rack = SubSeq(__write34.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write34.counter.rack, 0 + 1, Len(__write34.counter.rack))]] /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.rack = SubSeq(__write34.counter.rack, 1, 0) \o <<number11>> \o SubSeq(__write34.counter.rack, 0 + 1, Len(__write34.counter.rack))]] /\ atCounter' = <<>> /\ UNCHANGED <<customers, line, holders, atWindow>> ELSE LET number12 == call.ready.number IN LET ordered == call.ready.ordered IN LET made == call.ready.made IN LET number13 == number12 IN LET ordered2 == ordered IN LET made2 == made IN LET output5 == [ready |-> [number |-> number13]] IN LET number14 == output5.ready.number IN LET output8 == [ready |-> [number |-> number14]] IN LET number17 == output8.ready.number IN LET holder5 == SelectSeq(holders, LAMBDA holder4 : holder4.number = number17) IN IF ~Len(holder5) = 0 THEN LET copyKey7 == holder5[0 + 1].id IN IF ~copyKey7 \notin DOMAIN customers THEN LET __write36 == copyKey7 :> [customers[copyKey7] EXCEPT !.visit = "buzzed"] @@ customers IN deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.toGoWindow = __write34.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ customers' = copyKey7 :> [__write36[copyKey7] EXCEPT !.daydream = __write36[copyKey7].attention] @@ __write36 /\ UNCHANGED <<line, atCounter, holders, atWindow>> ELSE deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.toGoWindow = __write34.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write34 EXCEPT !.counter = [__write34.counter EXCEPT !.toGoWindow = __write34.counter.toGoWindow \union {[number |-> number13, ordered |-> ordered2, contents |-> made2]}]] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>

deli_kitchen_inbox_takes ==
    /\ Len(deli.kitchen_inbox) > 0
    /\ LET message2 == deli.kitchen_inbox[0 + 1] IN LET __write37 == [deli EXCEPT !.kitchen_inbox = Tail(deli.kitchen_inbox)] IN LET number18 == message2.accept.number IN LET item13 == message2.accept.item IN ~(\E slip4 \in {__write37.kitchen.rail[i] : i \in DOMAIN __write37.kitchen.rail} : slip4.number = number18) /\ (IF __write37.kitchen.onHand[item13] > 0 THEN LET __write38 == [__write37 EXCEPT !.kitchen = [__write37.kitchen EXCEPT !.onHand = [__write37.kitchen.onHand EXCEPT ![item13] = __write37.kitchen.onHand[item13] - 1]]] IN LET __write39 == [__write38 EXCEPT !.kitchen = [__write38.kitchen EXCEPT !.rail = Append(__write38.kitchen.rail, [number |-> number18, item |-> item13])]] IN IF __write39.kitchen.onHand[item13] = 0 /\ ~__write39.kitchen.vanCalled THEN LET __write40 == [__write39 EXCEPT !.kitchen = [__write39.kitchen EXCEPT !.vanCalled = TRUE]] IN LET __write41 == [__write40 EXCEPT !.kitchen = [__write40.kitchen EXCEPT !.van_inbox = Append(__write40.kitchen.van_inbox, [call |-> <<>>])]] IN deli' = [__write41 EXCEPT !.kitchen_outbox = Append(__write41.kitchen_outbox, [taken |-> [number |-> number18]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write39 EXCEPT !.kitchen_outbox = Append(__write39.kitchen_outbox, [taken |-> [number |-> number18]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>> ELSE deli' = [__write37 EXCEPT !.kitchen_outbox = Append(__write37.kitchen_outbox, [eightySixed |-> [number |-> number18, item |-> item13]])] /\ UNCHANGED <<customers, line, atCounter, holders, atWindow>>)

NoUnacceptedMessage ==
    /\ deli.kitchen.van_outbox = <<>> \/ ENABLED deli_kitchen_van_outbox_takes
    /\ deli.kitchen.van_inbox = <<>> \/ ENABLED deli_kitchen_van_inbox_takes
    /\ deli.kitchen_outbox = <<>> \/ ENABLED deli_kitchen_outbox_takes
    /\ deli.kitchen_inbox = <<>> \/ ENABLED deli_kitchen_inbox_takes

NoStuckMailbox == deli.kitchen.van_outbox /= <<>> \/ deli.kitchen.van_inbox /= <<>> \/ deli.kitchen_outbox /= <<>> \/ deli.kitchen_inbox /= <<>> => ENABLED ((\E id \in CustomerIDs : \E wants \in menu : \E attention \in 0..1 : walkIn(id, wants, attention)) \/ nextPlease \/ handOver \/ deli_kitchen_unload \/ deli_kitchen_van_receive \/ deli_kitchenSaid \/ deli_kitchen_receive \/ deli_kitchen_van_serveAnother \/ deli_kitchen_van_arrive \/ deli_kitchen_prepare \/ deli_kitchen_call \/ (\E copyID \in CustomerIDs : customers_collect(copyID)) \/ (\E copyID \in CustomerIDs : customers_leave(copyID)) \/ (\E copyID \in CustomerIDs : customers_lookUp(copyID)))

deli_kitchen_everySlipIsCalled == \A number \in {1, 2, 3} : []<>~(\E slip2 \in {deli.kitchen.rail[i] : i \in DOMAIN deli.kitchen.rail} : slip2.number = number)

deli_everyBuzzerComesBack == \A number2 \in {1, 2, 3} : []<>(number2 \in {deli.counter.rack[i] : i \in DOMAIN deli.counter.rack})

TypeOK ==
    /\ deli.kitchen.van \in [called: BOOLEAN, stopsMade: Int, position_route: {"serveAnother", "Done"}, position_drive: {"arrive", "Done"}] /\ deli.kitchen.rail \in Seq([number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}]) /\ (IF deli.kitchen.grill.tag = "empty" THEN DOMAIN deli.kitchen.grill = {"tag"} ELSE IF deli.kitchen.grill.tag = "cooking" THEN DOMAIN deli.kitchen.grill = {"tag", "slip"} /\ deli.kitchen.grill.slip \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE) /\ (\A key42 \in DOMAIN deli.kitchen.onHand : key42 \in {"blt", "grilledCheese", "reuben", "hotDog"} /\ deli.kitchen.onHand[key42] \in Int) /\ deli.kitchen.vanCalled \in BOOLEAN /\ (DOMAIN deli.kitchen.van_outbox = 1..Len(deli.kitchen.van_outbox) /\ (\A position43 \in DOMAIN deli.kitchen.van_outbox : IF DOMAIN deli.kitchen.van_outbox[position43] = {"arrived"} THEN deli.kitchen.van_outbox[position43].arrived = <<>> ELSE FALSE)) /\ (DOMAIN deli.kitchen.van_inbox = 1..Len(deli.kitchen.van_inbox) /\ (\A position44 \in DOMAIN deli.kitchen.van_inbox : IF DOMAIN deli.kitchen.van_inbox[position44] = {"call"} THEN deli.kitchen.van_inbox[position44].call = <<>> ELSE FALSE)) /\ deli.kitchen.position \in {"prepare", "call", "Done"} /\ deli.counter \in [rack: Seq({1, 2, 3}), toGoWindow: SUBSET [number: {1, 2, 3}, ordered: {"blt", "grilledCheese", "reuben", "hotDog"}, contents: {"blt", "grilledCheese", "reuben", "hotDog"}]] /\ (DOMAIN deli.kitchen_outbox = 1..Len(deli.kitchen_outbox) /\ (\A position45 \in DOMAIN deli.kitchen_outbox : IF DOMAIN deli.kitchen_outbox[position45] = {"taken"} THEN deli.kitchen_outbox[position45].taken \in [number: {1, 2, 3}] ELSE IF DOMAIN deli.kitchen_outbox[position45] = {"eightySixed"} THEN deli.kitchen_outbox[position45].eightySixed \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE IF DOMAIN deli.kitchen_outbox[position45] = {"ready"} THEN deli.kitchen_outbox[position45].ready \in [number: {1, 2, 3}, ordered: {"blt", "grilledCheese", "reuben", "hotDog"}, made: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE)) /\ (DOMAIN deli.kitchen_inbox = 1..Len(deli.kitchen_inbox) /\ (\A position46 \in DOMAIN deli.kitchen_inbox : IF DOMAIN deli.kitchen_inbox[position46] = {"accept"} THEN deli.kitchen_inbox[position46].accept \in [number: {1, 2, 3}, item: {"blt", "grilledCheese", "reuben", "hotDog"}] ELSE FALSE))
    /\ \A key47 \in DOMAIN customers : key47 \in CustomerIDs /\ customers[key47] \in [visit: {"outside", "inLine", "atCounter", "waiting", "buzzed", "atWindow", "done"}, wants: SUBSET {"blt", "grilledCheese", "reuben", "hotDog"}, attention: Int, inHand: Seq({1, 2, 3}), daydream: Int, ate: SUBSET {"blt", "grilledCheese", "reuben", "hotDog"}, position_visitTheDeli: {"collect", "leave", "Done"}, position_mind: {"lookUp", "Done"}]
    /\ line \in Seq([id: CustomerIDs, wants: {"blt", "grilledCheese", "reuben", "hotDog"}])
    /\ atCounter \in Seq(CustomerIDs)
    /\ holders \in Seq([number: {1, 2, 3}, id: CustomerIDs])
    /\ atWindow \in Seq({1, 2, 3})
====
