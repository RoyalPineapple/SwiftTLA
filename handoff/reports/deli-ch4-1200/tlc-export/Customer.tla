---- MODULE Customer ----
EXTENDS Integers, Sequences

VARIABLES visit, wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind, requestedEffects

vars == <<visit, wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind, requestedEffects>>

Init ==
    /\ visit = "outside"
    /\ wants = {}
    /\ attention = 0
    /\ inHand = <<>>
    /\ daydream = 0
    /\ ate = {}
    /\ position_visitTheDeli = "collect"
    /\ position_mind = "lookUp"
    /\ requestedEffects = <<>>

walkIn(item, turns) ==
    /\ visit' = "inLine"
    /\ wants' = {item}
    /\ attention' = turns
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<inHand, daydream, ate, position_visitTheDeli, position_mind>>

stepUp ==
    /\ visit' = "atCounter"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind>>

handed(number) ==
    /\ visit' = "waiting"
    /\ inHand' = <<number>>
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<wants, attention, daydream, ate, position_visitTheDeli, position_mind>>

eightySixed ==
    /\ visit' = "done"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind>>

buzz ==
    /\ visit' = "buzzed"
    /\ daydream' = attention
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<wants, attention, inHand, ate, position_visitTheDeli, position_mind>>

eat(item) ==
    /\ visit' = "done"
    /\ inHand' = <<>>
    /\ ate' = {item}
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<wants, attention, daydream, position_visitTheDeli, position_mind>>

collect ==
    /\ position_visitTheDeli = "collect"
    /\ visit = "done" \/ (visit = "buzzed" /\ daydream = 0)
    /\ IF visit = "buzzed" /\ ~Len(inHand) = 0 THEN visit' = "atWindow" /\ position_visitTheDeli' = "leave" /\ requestedEffects' = Append(<<>>, [pickup |-> [number |-> inHand[0 + 1]]]) /\ UNCHANGED <<wants, attention, inHand, daydream, ate, position_mind>> ELSE position_visitTheDeli' = "leave" /\ requestedEffects' = <<>> /\ UNCHANGED <<visit, wants, attention, inHand, daydream, ate, position_mind>>

collect_defined == position_visitTheDeli = "collect" => (visit = "done" \/ (visit = "buzzed" /\ daydream = 0) => (visit = "buzzed" /\ ~Len(inHand) = 0 => 0 \in 0..Len(inHand) - 1))

leave ==
    /\ position_visitTheDeli = "leave"
    /\ visit = "done"
    /\ position_visitTheDeli' = "Done"
    /\ requestedEffects' = Append(<<>>, [leave |-> <<>>])
    /\ UNCHANGED <<visit, wants, attention, inHand, daydream, ate, position_mind>>

lookUp ==
    /\ position_mind = "lookUp"
    /\ visit = "buzzed" /\ daydream > 0
    /\ daydream' = daydream - 1
    /\ position_mind' = "lookUp"
    /\ requestedEffects' = <<>>
    /\ UNCHANGED <<visit, wants, attention, inHand, ate, position_visitTheDeli>>

Terminating ==
    /\ position_visitTheDeli = "Done"
    /\ position_mind = "Done"
    /\ UNCHANGED vars

Next ==
    \/ \E item \in {"blt", "grilledCheese", "reuben", "hotDog"} : \E turns \in 0..1 : walkIn(item, turns)
    \/ stepUp
    \/ \E number \in {1, 2, 3} : handed(number)
    \/ eightySixed
    \/ buzz
    \/ \E item \in {"blt", "grilledCheese", "reuben", "hotDog"} : eat(item)
    \/ collect
    \/ leave
    \/ lookUp
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars((collect \/ leave) /\ (~UNCHANGED <<visit, wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind>> \/ requestedEffects' /= <<>>)) /\ WF_vars(lookUp /\ (~UNCHANGED <<visit, wants, attention, inHand, daydream, ate, position_visitTheDeli, position_mind>> \/ requestedEffects' /= <<>>))

leftHungry == visit = "done" /\ ate = {}

leftHungry_unreached == ~leftHungry

gotWhatTheyAskedFor == ate \subseteq wants

TypeOK ==
    /\ visit \in {"outside", "inLine", "atCounter", "waiting", "buzzed", "atWindow", "done"}
    /\ wants \in SUBSET {"blt", "grilledCheese", "reuben", "hotDog"}
    /\ attention \in Int
    /\ inHand \in Seq({1, 2, 3})
    /\ daydream \in Int
    /\ ate \in SUBSET {"blt", "grilledCheese", "reuben", "hotDog"}
    /\ position_visitTheDeli \in {"collect", "leave", "Done"}
    /\ position_mind \in {"lookUp", "Done"}
    /\ DOMAIN requestedEffects = 1..Len(requestedEffects) /\ (\A position \in DOMAIN requestedEffects : IF DOMAIN requestedEffects[position] = {"pickup"} THEN requestedEffects[position].pickup \in [number: {1, 2, 3}] ELSE IF DOMAIN requestedEffects[position] = {"leave"} THEN requestedEffects[position].leave = <<>> ELSE FALSE)
====
