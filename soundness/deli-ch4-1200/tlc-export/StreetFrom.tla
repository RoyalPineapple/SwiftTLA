---- MODULE StreetFrom ----
EXTENDS Street, TLC
CONSTANTS C1, C2
InitP ==
/\ atCounter = <<C1>>
/\ line = <<>>
/\ holders = <<[number |-> 2, id |-> C2]>>
/\ deli = [kitchen |-> [van |-> [called |-> FALSE, stopsMade |-> 0, position_route |-> "serveAnother", position_drive |-> "arrive"], rail |-> <<[item |-> "reuben", number |-> 2]>>, grill |-> [tag |-> "empty"], onHand |-> [reuben |-> 0, blt |-> 2, grilledCheese |-> 2, hotDog |-> 2], vanCalled |-> TRUE, van_outbox |-> <<>>, van_inbox |-> <<[call |-> <<>>]>>, position |-> "prepare"], counter |-> [rack |-> <<3>>, toGoWindow |-> {}], kitchen_outbox |-> <<>>, kitchen_inbox |-> <<[accept |-> [item |-> "reuben", number |-> 1]]>>]
/\ customers = (C1 :> [visit |-> "atCounter", inHand |-> <<>>, daydream |-> 0, attention |-> 0, position_visitTheDeli |-> "collect", position_mind |-> "lookUp", wants |-> {"reuben"}, ate |-> {}] @@ C2 :> [visit |-> "waiting", inHand |-> <<2>>, daydream |-> 0, attention |-> 0, position_visitTheDeli |-> "collect", position_mind |-> "lookUp", wants |-> {"reuben"}, ate |-> {}])
/\ atWindow = <<>>
Lvl == TLCGet("level") < 3
====
