---- MODULE DependentDivisionInitialModel ----
EXTENDS Integers, FiniteSets, Sequences

VARIABLES divisor, quotient, pc

vars == <<divisor, quotient, pc>>

stay == (((pc = "stay")) = TRUE /\ (LET __atomic_0 == quotient IN ((TRUE /\ quotient' = __atomic_0) /\ (pc' = "Done" /\ UNCHANGED divisor))))
Terminating == (((((pc = "Done")) = TRUE /\ UNCHANGED pc) /\ (UNCHANGED divisor /\ UNCHANGED quotient)) /\ UNCHANGED pc)

Init ==
  /\ divisor \in {0, 1}
  /\ (IF (IF divisor # 0 THEN (IF (IF divisor # -1 THEN TRUE ELSE 1 # ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)) THEN TRUE ELSE FALSE) ELSE FALSE) THEN quotient = (LET __DependentDivisionInitialModel_dividend0 == 1 IN (LET __DependentDivisionInitialModel_divisor1 == divisor IN (IF __DependentDivisionInitialModel_divisor1 < 0 THEN (-__DependentDivisionInitialModel_dividend0) \div (-__DependentDivisionInitialModel_divisor1) ELSE __DependentDivisionInitialModel_dividend0 \div __DependentDivisionInitialModel_divisor1))) ELSE FALSE)
  /\ pc = "stay"
  /\ (IF (divisor >= (-2 * 1000000000 - 147483648) /\ divisor <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE divisor \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))
  /\ (IF (quotient >= (-2 * 1000000000 - 147483648) /\ quotient <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE quotient \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))

__SwiftTLAInitialDivisionByZeroFailure1(__SwiftTLAInitialFailedOperands1) == (\E __SwiftTLAInitialValue0 \in {0, 1}: (IF (IF (__SwiftTLAInitialValue0 >= (-2 * 1000000000 - 147483648) /\ __SwiftTLAInitialValue0 <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE __SwiftTLAInitialValue0 \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807)) THEN (IF ~(__SwiftTLAInitialValue0 # 0) THEN __SwiftTLAInitialFailedOperands1 = __SwiftTLAInitialValue0 ELSE FALSE) ELSE FALSE))
__SwiftTLAInitialOverflowFailure1(__SwiftTLAInitialFailedOperands1_) == (\E __SwiftTLAInitialValue0 \in {0, 1}: (IF (IF (__SwiftTLAInitialValue0 >= (-2 * 1000000000 - 147483648) /\ __SwiftTLAInitialValue0 <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE __SwiftTLAInitialValue0 \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807)) THEN (IF (IF __SwiftTLAInitialValue0 # 0 THEN ~((IF __SwiftTLAInitialValue0 # -1 THEN TRUE ELSE 1 # ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808))) ELSE FALSE) THEN __SwiftTLAInitialFailedOperands1_ = <<1, __SwiftTLAInitialValue0>> ELSE FALSE) ELSE FALSE))
__SwiftTLAInitialOverflowOperation1 == "division"
__SwiftTLAAnyInitialEvaluationFailure == ((\E __SwiftTLAInitialValue0 \in {0, 1}: (IF (IF (__SwiftTLAInitialValue0 >= (-2 * 1000000000 - 147483648) /\ __SwiftTLAInitialValue0 <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE __SwiftTLAInitialValue0 \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807)) THEN ~(__SwiftTLAInitialValue0 # 0) ELSE FALSE))) \/ ((\E __SwiftTLAInitialValue0 \in {0, 1}: (IF (IF (__SwiftTLAInitialValue0 >= (-2 * 1000000000 - 147483648) /\ __SwiftTLAInitialValue0 <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE __SwiftTLAInitialValue0 \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807)) THEN (IF __SwiftTLAInitialValue0 # 0 THEN ~((IF __SwiftTLAInitialValue0 # -1 THEN TRUE ELSE 1 # ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808))) ELSE FALSE) ELSE FALSE)))

Next ==
  \/ stay
  \/ Terminating

Spec ==
  /\ Init
  /\ [][Next]_<<divisor, quotient, pc>>

====
