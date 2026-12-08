---- MODULE FiniteCheckedRecordView ----
EXTENDS Integers, FiniteSets, Sequences

VARIABLES level, pc

vars == <<level, pc>>

inspect == (((((pc = "inspect")) = TRUE /\ (IF (IF FALSE THEN TRUE ELSE FALSE) THEN ((((LET _checkedValue == level IN CASE FALSE -> _checkedValue)).count = 0)) = TRUE ELSE FALSE)) /\ (TRUE /\ pc' = "Done")) /\ UNCHANGED level)
__SwiftTLANoMatchingCaseFailure0 == (((pc = "inspect")) = TRUE /\ ~(FALSE))
__SwiftTLAAnyEvaluationFailure0 == (IF (pc = "inspect") THEN ~((IF FALSE THEN TRUE ELSE FALSE)) ELSE FALSE)
Terminating == ((((pc = "Done")) = TRUE /\ UNCHANGED pc) /\ (UNCHANGED level /\ UNCHANGED pc))
__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)

Init ==
  /\ level = 1
  /\ pc = "inspect"

Next ==
  \/ inspect
  \/ Terminating

Spec ==
  /\ Init
  /\ [][Next]_<<level, pc>>

====
