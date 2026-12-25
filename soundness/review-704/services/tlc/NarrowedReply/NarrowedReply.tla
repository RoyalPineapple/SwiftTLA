---- MODULE NarrowedReply ----

CONSTANT None

CONSTANTS no, yes

VARIABLES heardNo, position, answer

vars == <<heardNo, position, answer>>

Init ==
    /\ heardNo = FALSE
    /\ position = "oracle_ask"
    /\ answer = None

oracle_ask ==
    /\ position = "oracle_ask"
    /\ \E answer4 \in {yes, no} : position' = "record" /\ answer' = answer4 /\ UNCHANGED heardNo

record ==
    /\ position = "record"
    /\ LET answer2 == answer IN LET answer3 == answer2 IN heardNo' = (answer3 = no) /\ position' = "Done" /\ UNCHANGED answer

record_defined == position = "record" => answer /= None

Terminating ==
    /\ position = "Done"
    /\ UNCHANGED vars

Next ==
    \/ oracle_ask
    \/ record
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ WF_vars(oracle_ask \/ record)

canHearNo == heardNo

canHearNo_unreached == ~canHearNo

TypeOK ==
    /\ heardNo \in BOOLEAN
    /\ position \in {"oracle_ask", "record", "Done"}
    /\ answer \in {yes, no} \union {None}
====
