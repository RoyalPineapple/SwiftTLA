---- MODULE GeneratedCheckedEqualityProofModel ----
\* SwiftTLA configured integers: int64-v1
\* SwiftTLA formal strings: utf8-v1
EXTENDS Integers, FiniteSets, Sequences
LOCAL __GeneratedCheckedEqualityProofModel_Int64Math == INSTANCE Integers
LOCAL __GeneratedCheckedEqualityProofModel_Int64Seq == INSTANCE Sequences
LOCAL __GeneratedCheckedEqualityProofModel_Int64Add(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) ==
    LET __GeneratedCheckedEqualityProofModel_Int64Low == __GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64A[5], __GeneratedCheckedEqualityProofModel_Int64B[5])
        __GeneratedCheckedEqualityProofModel_Int64Second == __GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64A[4], __GeneratedCheckedEqualityProofModel_Int64B[4]), __GeneratedCheckedEqualityProofModel_Int64Math!\div(__GeneratedCheckedEqualityProofModel_Int64Low, 65536))
        __GeneratedCheckedEqualityProofModel_Int64First == __GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64A[3], __GeneratedCheckedEqualityProofModel_Int64B[3]), __GeneratedCheckedEqualityProofModel_Int64Math!\div(__GeneratedCheckedEqualityProofModel_Int64Second, 65536))
        __GeneratedCheckedEqualityProofModel_Int64High == __GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64Math!+(__GeneratedCheckedEqualityProofModel_Int64A[2], __GeneratedCheckedEqualityProofModel_Int64B[2]), __GeneratedCheckedEqualityProofModel_Int64Math!\div(__GeneratedCheckedEqualityProofModel_Int64First, 65536))
    IN <<"__SwiftTLA_UTF8_V1__INT64", __GeneratedCheckedEqualityProofModel_Int64High, __GeneratedCheckedEqualityProofModel_Int64Math!%(__GeneratedCheckedEqualityProofModel_Int64First, 65536), __GeneratedCheckedEqualityProofModel_Int64Math!%(__GeneratedCheckedEqualityProofModel_Int64Second, 65536), __GeneratedCheckedEqualityProofModel_Int64Math!%(__GeneratedCheckedEqualityProofModel_Int64Low, 65536)>>
LOCAL __GeneratedCheckedEqualityProofModel_Int64CanAdd(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) ==
    LET __GeneratedCheckedEqualityProofModel_Int64High == __GeneratedCheckedEqualityProofModel_Int64Add(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B)[2]
    IN __GeneratedCheckedEqualityProofModel_Int64Math!<=(-32768, __GeneratedCheckedEqualityProofModel_Int64High) /\ __GeneratedCheckedEqualityProofModel_Int64Math!<=(__GeneratedCheckedEqualityProofModel_Int64High, 32767)
LOCAL __GeneratedCheckedEqualityProofModel_Int64Less(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) ==
    IF __GeneratedCheckedEqualityProofModel_Int64A[2] # __GeneratedCheckedEqualityProofModel_Int64B[2] THEN __GeneratedCheckedEqualityProofModel_Int64Math!<(__GeneratedCheckedEqualityProofModel_Int64A[2], __GeneratedCheckedEqualityProofModel_Int64B[2])
    ELSE IF __GeneratedCheckedEqualityProofModel_Int64A[3] # __GeneratedCheckedEqualityProofModel_Int64B[3] THEN __GeneratedCheckedEqualityProofModel_Int64Math!<(__GeneratedCheckedEqualityProofModel_Int64A[3], __GeneratedCheckedEqualityProofModel_Int64B[3])
    ELSE IF __GeneratedCheckedEqualityProofModel_Int64A[4] # __GeneratedCheckedEqualityProofModel_Int64B[4] THEN __GeneratedCheckedEqualityProofModel_Int64Math!<(__GeneratedCheckedEqualityProofModel_Int64A[4], __GeneratedCheckedEqualityProofModel_Int64B[4])
    ELSE __GeneratedCheckedEqualityProofModel_Int64Math!<(__GeneratedCheckedEqualityProofModel_Int64A[5], __GeneratedCheckedEqualityProofModel_Int64B[5])
LOCAL __GeneratedCheckedEqualityProofModel_Int64LessEqual(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) == ~__GeneratedCheckedEqualityProofModel_Int64Less(__GeneratedCheckedEqualityProofModel_Int64B, __GeneratedCheckedEqualityProofModel_Int64A)
LOCAL __GeneratedCheckedEqualityProofModel_Int64Greater(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) == __GeneratedCheckedEqualityProofModel_Int64Less(__GeneratedCheckedEqualityProofModel_Int64B, __GeneratedCheckedEqualityProofModel_Int64A)
LOCAL __GeneratedCheckedEqualityProofModel_Int64GreaterEqual(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B) == ~__GeneratedCheckedEqualityProofModel_Int64Less(__GeneratedCheckedEqualityProofModel_Int64A, __GeneratedCheckedEqualityProofModel_Int64B)
LOCAL __GeneratedCheckedEqualityProofModel_Int64InRange(__GeneratedCheckedEqualityProofModel_Int64A) ==
    IF __GeneratedCheckedEqualityProofModel_Int64Seq!Len(__GeneratedCheckedEqualityProofModel_Int64A) # 5 THEN FALSE
    ELSE /\ __GeneratedCheckedEqualityProofModel_Int64A[1] = "__SwiftTLA_UTF8_V1__INT64"
         /\ __GeneratedCheckedEqualityProofModel_Int64Math!<=(-32768, __GeneratedCheckedEqualityProofModel_Int64A[2]) /\ __GeneratedCheckedEqualityProofModel_Int64Math!<=(__GeneratedCheckedEqualityProofModel_Int64A[2], 32767)
         /\ \A __GeneratedCheckedEqualityProofModel_Int64Low \in __GeneratedCheckedEqualityProofModel_Int64Math!..(3, 5) :
               __GeneratedCheckedEqualityProofModel_Int64Math!<=(0, __GeneratedCheckedEqualityProofModel_Int64A[__GeneratedCheckedEqualityProofModel_Int64Low]) /\ __GeneratedCheckedEqualityProofModel_Int64Math!<=(__GeneratedCheckedEqualityProofModel_Int64A[__GeneratedCheckedEqualityProofModel_Int64Low], 65535)

VARIABLES left, right, matched

vars == <<left, right, matched>>

compare == (IF __GeneratedCheckedEqualityProofModel_Int64CanAdd(left, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>) THEN (LET __atomic_0 == (__GeneratedCheckedEqualityProofModel_Int64Add(left, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>) = right) IN (LET __atomic_1 == __atomic_0 IN ((TRUE /\ matched' = __atomic_1) /\ (UNCHANGED left /\ UNCHANGED right)))) ELSE FALSE)
__SwiftTLAOverflowFailure0 == ~(__GeneratedCheckedEqualityProofModel_Int64CanAdd(left, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>))
__SwiftTLAOverflowOperands0 == <<left, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>>>
__SwiftTLAOverflowOperation0 == "addition"
__SwiftTLAAnyEvaluationFailure0 == ~(__GeneratedCheckedEqualityProofModel_Int64CanAdd(left, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 1>>))
__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)

Init ==
  /\ left \in {<<"__SwiftTLA_UTF8_V1__INT64", 32767, 65535, 65535, 65535>>, <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>}
  /\ right = <<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 3>>
  /\ matched = FALSE
  /\ __GeneratedCheckedEqualityProofModel_Int64InRange(left)
  /\ __GeneratedCheckedEqualityProofModel_Int64InRange(right)

Next == compare

Spec ==
  /\ Init
  /\ [][Next]_<<left, right, matched>>

====
