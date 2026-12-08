---- MODULE ConditionalStepProofModel ----
EXTENDS Integers, FiniteSets, Sequences

VARIABLES chooseFirst, value, pc

vars == <<chooseFirst, value, pc>>

choose == (((pc = "choose")) = TRUE /\ (LET __atomic_0 == (~chooseFirst) IN (IF __atomic_0 THEN ((LET __atomic_1 == 1 IN ((TRUE /\ chooseFirst' = __atomic_0) /\ (value' = __atomic_1 /\ pc' = "Done")))) ELSE ((LET __atomic_2 == 2 IN ((TRUE /\ chooseFirst' = __atomic_0) /\ (value' = __atomic_2 /\ pc' = "Done")))))))
Terminating == (((((pc = "Done")) = TRUE /\ UNCHANGED pc) /\ (UNCHANGED chooseFirst /\ UNCHANGED value)) /\ UNCHANGED pc)

Init ==
  /\ chooseFirst \in {FALSE, TRUE}
  /\ value = 0
  /\ pc = "choose"
  /\ (IF (value >= (-2 * 1000000000 - 147483648) /\ value <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE value \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))

Next ==
  \/ choose
  \/ Terminating

Spec ==
  /\ Init
  /\ [][Next]_<<chooseFirst, value, pc>>
  /\ WF_<<chooseFirst, value, pc>>(Next)

====
