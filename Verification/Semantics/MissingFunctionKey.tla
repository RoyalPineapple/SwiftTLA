---- MODULE MissingFunctionKey ----
EXTENDS Integers, FiniteSets, Sequences

VARIABLES table, key, result

vars == <<table, key, result>>

read == (IF (IF (key \in DOMAIN (table)) THEN TRUE ELSE FALSE) THEN (LET __atomic_0 == table[key] IN ((TRUE /\ result' = __atomic_0) /\ (UNCHANGED table /\ UNCHANGED key))) ELSE FALSE)
__SwiftTLAFunctionArgumentOutsideDomainFailure0 == ~((key \in DOMAIN (table)))
__SwiftTLAAnyEvaluationFailure0 == ~((IF (key \in DOMAIN (table)) THEN TRUE ELSE FALSE))
__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)

Init ==
  /\ table = [__binder_selected \in {0} |-> 42]
  /\ key = 1
  /\ result = 0
  /\ (IF (key >= (-2 * 1000000000 - 147483648) /\ key <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE key \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))
  /\ (IF (result >= (-2 * 1000000000 - 147483648) /\ result <= (2 * 1000000000 + 147483647)) THEN TRUE ELSE result \in ((-9 * 1000000000 - 223372036) * 1000000000 - 854775808)..((9 * 1000000000 + 223372036) * 1000000000 + 854775807))

Next == read

Spec ==
  /\ Init
  /\ [][Next]_<<table, key, result>>

====
