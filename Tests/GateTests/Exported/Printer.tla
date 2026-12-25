---- MODULE Printer ----
EXTENDS Integers, Sequences

CONSTANT None

CONSTANTS Glossy, plain

VARIABLES queue, done, tray

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftDiv(a, b) == IF (a < 0) = (b < 0) THEN SwiftAbs(a) \div SwiftAbs(b) ELSE -SwiftAbs(a) \div SwiftAbs(b)

SwiftRem(a, b) == a - b * SwiftDiv(a, b)

jobs == 1..4 - 1

vars == <<queue, done, tray>>

waiting == {queue[i] : i \in DOMAIN queue}

doubled == {each * 2 : each \in done}

lengths == [i \in DOMAIN queue |-> LET job == queue[i] IN job + Len(queue)]

Init ==
    /\ queue = <<>>
    /\ done = {}
    /\ tray = <<plain, Glossy>>

submit(job) ==
    /\ ~job \in {queue[i] : i \in DOMAIN queue} /\ ~job \in done
    /\ IF Len(queue) = 0 THEN TRUE ELSE queue[Len(queue) - 1 + 1] < job
    /\ queue' = Append(queue, job)
    /\ UNCHANGED <<done, tray>>

submit_defined == \A job \in jobs : ~job \in {queue[i] : i \in DOMAIN queue} /\ ~job \in done => Len(queue) = 0 \/ Len(queue) - 1 \in 0..Len(queue) - 1

print ==
    /\ ~(IF Len(queue) = 0 THEN None ELSE queue[0 + 1]) = None
    /\ queue' = Tail(queue)
    /\ done' = done \union {queue[0 + 1]}
    /\ tray' = SubSeq(tray, 2, Len(tray)) \o <<plain>>

print_defined == (Len(queue) = 0 \/ 0 \in 0..Len(queue) - 1) /\ (~(IF Len(queue) = 0 THEN None ELSE queue[0 + 1]) = None => 0 \in 0..Len(queue) - 1 /\ queue /= <<>>)

recall(job) == \E __write \in {done \ {job}} : done' = __write \union (waiting \intersect {job}) /\ UNCHANGED <<queue, tray>>

Next ==
    \/ \E job \in jobs : submit(job)
    \/ print
    \/ \E job \in done : recall(job)

Spec == Init /\ [][Next]_vars

jobsAreKnown == waiting \union done \subseteq jobs /\ done \intersect waiting = {}

queueIsInOrder_defined == 0 <= Len(queue) /\ (\A each2 \in 0..Len(queue) - 1 : each2 = 0 \/ (each2 - 1 \in 0..Len(queue) - 1 /\ each2 \in 0..Len(queue) - 1))

queueIsInOrder == \A each2 \in 0..Len(queue) - 1 : IF each2 = 0 THEN TRUE ELSE queue[each2 - 1 + 1] < queue[each2 + 1]

doubledAreEven_defined == \A each3 \in doubled : 2 /= 0

doubledAreEven == (\A each3 \in doubled : SwiftRem(each3, 2) = 0) /\ Len(lengths) = Len(queue)

trayIsFull_defined == Len(tray) = 2 => Len(tray) - 1 \in 0..Len(tray) - 1

trayIsFull == (Len(tray) = 2 /\ tray[Len(tray) - 1 + 1] = plain) \/ (done = {} /\ waiting \subseteq jobs)

TypeOK ==
    /\ queue \in Seq(Int)
    /\ done \in SUBSET Int
    /\ tray \in Seq({plain, Glossy})
====
