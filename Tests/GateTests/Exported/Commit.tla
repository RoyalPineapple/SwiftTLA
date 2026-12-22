---- MODULE Commit ----
EXTENDS Integers, TLC

CONSTANT None

VARIABLES prepared, decided, position_participant, position_coordinator

participants == 0..1

vars == <<prepared, decided, position_participant, position_coordinator>>

Init ==
    /\ prepared = {}
    /\ decided = FALSE
    /\ position_participant = [id \in participants |-> "prepare"]
    /\ position_coordinator = "decide"

prepare(id) ==
    /\ position_participant[id] = "prepare"
    /\ LET id2 == id IN prepared' = prepared \union {id2} /\ position_participant' = id :> "learn" @@ position_participant /\ UNCHANGED <<decided, position_coordinator>>

prepare_defined == \A id \in participants : id \in DOMAIN position_participant

learn(id) ==
    /\ position_participant[id] = "learn"
    /\ LET id3 == id IN decided /\ position_participant' = id :> "finished" @@ position_participant /\ UNCHANGED <<prepared, decided, position_coordinator>>

learn_defined == \A id \in participants : id \in DOMAIN position_participant

decide ==
    /\ position_coordinator = "decide"
    /\ prepared = participants
    /\ decided' = TRUE
    /\ position_coordinator' = "finished"
    /\ UNCHANGED <<prepared, position_participant>>

Terminating ==
    /\ \A id4 \in participants : position_participant[id4] = "finished"
    /\ position_coordinator = "finished"
    /\ UNCHANGED vars

Next ==
    \/ \E id \in participants : prepare(id)
    \/ \E id \in participants : learn(id)
    \/ decide
    \/ Terminating

Spec == Init /\ [][Next]_vars /\ (\A id \in participants : WF_vars(prepare(id) \/ learn(id))) /\ WF_vars(decide)

decidesAfterEveryonePrepared == position_coordinator /= "finished" \/ prepared = participants

learnsOnlyADecision == \A each \in participants : (IF each \in DOMAIN position_participant THEN position_participant[each] ELSE None) /= "finished" \/ decided

everyoneLearns == <>(\A each2 \in participants : (IF each2 \in DOMAIN position_participant THEN position_participant[each2] ELSE None) = "finished")

TypeOK ==
    /\ prepared \in SUBSET Int
    /\ decided \in BOOLEAN
    /\ \A key \in DOMAIN position_participant : key \in Int /\ position_participant[key] \in {"prepare", "learn", "finished"}
    /\ position_coordinator \in {"decide", "finished"}
====
