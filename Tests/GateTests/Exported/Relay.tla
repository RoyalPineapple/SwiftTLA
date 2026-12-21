---- MODULE Relay ----
EXTENDS Integers, Sequences

CONSTANT None

VARIABLES sent, received, reported, position, message, total

messages == <<3, 1, 2>>

vars == <<sent, received, reported, position, message, total>>

Init ==
    /\ sent = 0
    /\ received = <<>>
    /\ reported = None
    /\ position = "next"
    /\ message = None
    /\ total = None

next ==
    /\ position = "next"
    /\ IF sent < Len(messages) THEN IF ~messages[(sent + 1) - 1 + 1] = None THEN sent' = sent + 1 /\ position' = "deliver" /\ message' = messages[(sent + 1) - 1 + 1] /\ UNCHANGED <<received, reported, total>> ELSE sent' = sent + 1 /\ position' = "count" /\ message' = messages[(sent + 1) - 1 + 1] /\ UNCHANGED <<received, reported, total>> ELSE position' = "count" /\ message' = None /\ UNCHANGED <<sent, received, reported, total>>

next_defined == position = "next" => (sent < Len(messages) => (sent + 1) - 1 \in 0..Len(messages) - 1 /\ (sent + 1) - 1 \in 0..Len(messages) - 1)

deliver ==
    /\ position = "deliver"
    /\ LET message3 == message IN LET message2 == message3 IN received' = Append(received, message2) /\ position' = "next" /\ UNCHANGED <<sent, reported, message, total>>

deliver_defined == position = "deliver" => message /= None

count ==
    /\ position = "count"
    /\ position' = "report"
    /\ total' = Len(received)
    /\ UNCHANGED <<sent, received, reported, message>>

report ==
    /\ position = "report"
    /\ LET total3 == total IN LET total2 == total3 IN reported' = total2 /\ position' = "finished" /\ UNCHANGED <<sent, received, message, total>>

report_defined == position = "report" => total /= None

Terminating ==
    /\ position = "finished"
    /\ UNCHANGED vars

Next ==
    \/ next
    \/ deliver
    \/ count
    \/ report
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(next) /\ WF_vars(deliver) /\ WF_vars(count) /\ WF_vars(report)

deliveredInOrder == Len(received) <= sent

reportsEverything == <>(reported = Len(messages))

TypeOK ==
    /\ sent \in Int
    /\ received \in Seq(Int)
    /\ reported \in Int \union {None}
    /\ position \in {"next", "deliver", "count", "report", "finished"}
    /\ message \in Int \union {None}
    /\ total \in Int \union {None}
====
