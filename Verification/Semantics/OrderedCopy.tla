---- MODULE OrderedCopy ----
\* SwiftTLA formal strings: utf8-v1
EXTENDS Integers, FiniteSets, Sequences

CONSTANTS OrderedIntMin, OrderedIntMax

VARIABLES x, y, pc

vars == <<x, y, pc>>

copy == (((pc = "copy")) = TRUE /\ (IF (IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE)) THEN (LET __atomic_0 == (x + 1) IN (LET __atomic_1 == __atomic_0 IN ((TRUE /\ x' = __atomic_0) /\ (y' = __atomic_1 /\ pc' = "repeatWrites")))) ELSE FALSE))
__SwiftTLAOverflowFailure0 == (((pc = "copy")) = TRUE /\ ~((IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE))))
__SwiftTLAOverflowOperands0 == <<x, 1>>
__SwiftTLAOverflowOperation0 == "addition"
__SwiftTLAOverflowBefore0 == (IF __SwiftTLAOverflowFailure0 THEN <<>> ELSE <<>>)
__SwiftTLAAnyEvaluationFailure0 == (IF (pc = "copy") THEN ~((IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE))) ELSE FALSE)
repeatWrites == (((pc = "repeatWrites")) = TRUE /\ (IF (IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE)) THEN (LET __atomic_2 == (x + 1) IN (IF (IF (__atomic_2 >= -1000000000 /\ __atomic_2 <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN __atomic_2 <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN __atomic_2 >= OrderedIntMin - (1) ELSE TRUE)) THEN (LET __atomic_3 == (__atomic_2 + 1) IN ((TRUE /\ x' = __atomic_3) /\ (pc' = "Done" /\ UNCHANGED y))) ELSE FALSE)) ELSE FALSE))
__SwiftTLAOverflowFailure1 == (((pc = "repeatWrites")) = TRUE /\ ~((IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE))))
__SwiftTLAOverflowOperands1 == <<x, 1>>
__SwiftTLAOverflowOperation1 == "addition"
__SwiftTLAOverflowBefore1 == (IF __SwiftTLAOverflowFailure1 THEN <<>> ELSE <<>>)
__SwiftTLAOverflowFailure1_1 == (((pc = "repeatWrites")) = TRUE /\ (IF (IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE)) THEN (LET __atomic_2 == (x + 1) IN ~((IF (__atomic_2 >= -1000000000 /\ __atomic_2 <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN __atomic_2 <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN __atomic_2 >= OrderedIntMin - (1) ELSE TRUE)))) ELSE FALSE))
__SwiftTLAOverflowOperands1_1 == (LET __atomic_2 == (x + 1) IN <<__atomic_2, 1>>)
__SwiftTLAOverflowOperation1_1 == "addition"
__SwiftTLAOverflowBefore1_1 == (IF __SwiftTLAOverflowFailure1_1 THEN (LET __atomic_2 == (x + 1) IN <<__atomic_2>>) ELSE <<>>)
__SwiftTLAAnyEvaluationFailure1 == (IF (pc = "repeatWrites") THEN (~((IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE))) \/ (IF (IF (x >= -1000000000 /\ x <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN x <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN x >= OrderedIntMin - (1) ELSE TRUE)) THEN (LET __atomic_2 == (x + 1) IN ~((IF (__atomic_2 >= -1000000000 /\ __atomic_2 <= 1000000000 /\ 1 >= -1000000000 /\ 1 <= 1000000000) THEN TRUE ELSE (IF 1 > 0 THEN __atomic_2 <= OrderedIntMax - (1) ELSE IF 1 < 0 THEN __atomic_2 >= OrderedIntMin - (1) ELSE TRUE)))) ELSE FALSE)) ELSE FALSE)
Terminating == (((((pc = "Done")) = TRUE /\ UNCHANGED pc) /\ (UNCHANGED x /\ UNCHANGED y)) /\ UNCHANGED pc)
__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0) /\ ~(__SwiftTLAAnyEvaluationFailure1)

Init ==
  /\ x = 1
  /\ y = 0
  /\ pc = "copy"
  /\ (IF (x >= (-2 * 1000000000 - 147483648) /\ x <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE x \in OrderedIntMin..OrderedIntMax)
  /\ (IF (y >= (-2 * 1000000000 - 147483648) /\ y <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE y \in OrderedIntMin..OrderedIntMax)

Next ==
  \/ copy
  \/ repeatWrites
  \/ Terminating

Spec ==
  /\ Init
  /\ [][Next]_<<x, y, pc>>

====
