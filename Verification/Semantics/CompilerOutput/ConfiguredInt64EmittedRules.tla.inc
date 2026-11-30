LOCAL INSTANCE TLAPS

(***************************************************************************)
(* Before committing an arithmetic result, the renderer checks the signed  *)
(* high limb. The three lower limbs hold remainders and transfer their     *)
(* quotients to the next position. Replacing each quotient and remainder  *)
(* pair by the original column total recovers the mathematical sum.       *)
(***************************************************************************)

ConfiguredRadix == 65536
ConfiguredLimb == 0..65535
ConfiguredHigh == -32768..32767
ConfiguredValues == {"__SwiftTLA_UTF8_V1__INT64"} \X ConfiguredHigh
                    \X ConfiguredLimb \X ConfiguredLimb \X ConfiguredLimb
ConfiguredSigned == (-32768 * 281474976710656)..(32768 * 281474976710656 - 1)
ConfiguredDecode(v) == ((v[2] * 65536 + v[3]) * 65536 + v[4]) * 65536 + v[5]

THEOREM ConfiguredColumnDivision ==
    ASSUME NEW total \in Int, 0 <= total
    PROVE /\ total = 65536 * (WideMath!\div(total, 65536)) + WideMath!%(total, 65536)
          /\ WideMath!%(total, 65536) \in ConfiguredLimb
BY SMT DEF ConfiguredLimb

THEOREM ConfiguredBoundsFromHighLimb ==
    ASSUME NEW h \in Int, NEW r \in Int, 0 <= r, r < 281474976710656
    PROVE h * 281474976710656 + r \in ConfiguredSigned <=> h \in ConfiguredHigh
<1> DEFINE n == h * 281474976710656 + r
<1>int. n \in Int
    BY SMT DEF n
<1>range. 0 <= r /\ r < 281474976710656
    OBVIOUS
<1>lower. -32768 * 281474976710656 <= n <=> -32768 <= h
    <2>yes. CASE -32768 <= h
        BY ONLY <1>range, <2>yes, SMT DEF n
    <2>below. CASE h < -32768
        <3>previous. h <= -32769
            BY ONLY <2>below, SMT
        <3>. QED BY ONLY <1>range, <2>below, <3>previous, SMT DEF n
    <2>. QED BY ONLY <2>yes, <2>below, SMT
<1>upper. n <= 32768 * 281474976710656 - 1 <=> h <= 32767
    <2>yes. CASE h <= 32767
        <3>previous. r <= 281474976710655
            BY SMT
        <3>. QED BY ONLY <2>yes, <3>previous, SMT DEF n
    <2>above. CASE 32767 < h
        <3>next. 32768 <= h
            BY ONLY <2>above, SMT
        <3>. QED BY ONLY <1>range, <2>above, <3>next, SMT DEF n
    <2>. QED BY ONLY <2>yes, <2>above, SMT
<1> QED BY ONLY <1>int, <1>lower, <1>upper, SMT DEF n, ConfiguredSigned, ConfiguredHigh

THEOREM ConfiguredEmittedAddRefinesSignedAddition ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE /\ ConfiguredDecode(WideAdd(a, b)) = ConfiguredDecode(a) + ConfiguredDecode(b)
          /\ (WideCanAdd(a, b) <=> ConfiguredDecode(a) + ConfiguredDecode(b) \in ConfiguredSigned)
          /\ (WideCanAdd(a, b) <=> WideAdd(a, b) \in ConfiguredValues)
<1>typed. /\ a[2] \in ConfiguredHigh /\ b[2] \in ConfiguredHigh
          /\ \A i \in 3..5 : a[i] \in ConfiguredLimb /\ b[i] \in ConfiguredLimb
    BY SMT DEF ConfiguredValues
<1> DEFINE lo == WideMath!+(a[5], b[5])
           mid == WideMath!+(WideMath!+(a[4], b[4]), WideMath!\div(lo, 65536))
           hi == WideMath!+(WideMath!+(a[3], b[3]), WideMath!\div(mid, 65536))
           top == WideMath!+(WideMath!+(a[2], b[2]), WideMath!\div(hi, 65536))
           digit(n) == WideMath!%(n, 65536)
           carry(n) == WideMath!\div(n, 65536)
<1>lo. lo \in Int /\ 0 <= lo
    BY <1>typed, SMT DEF lo, ConfiguredLimb
<1>mid. mid \in Int /\ 0 <= mid
    BY <1>typed, <1>lo, SMT DEF mid, ConfiguredLimb
<1>hi. hi \in Int /\ 0 <= hi
    BY <1>typed, <1>mid, SMT DEF hi, ConfiguredLimb
<1>top. top \in Int
    BY <1>typed, <1>hi, SMT DEF top, ConfiguredHigh
<1>lowColumn. lo = 65536 * carry(lo) + digit(lo) /\ digit(lo) \in ConfiguredLimb
    BY <1>lo, ConfiguredColumnDivision DEF carry, digit
<1>midColumn. mid = 65536 * carry(mid) + digit(mid) /\ digit(mid) \in ConfiguredLimb
    BY <1>mid, ConfiguredColumnDivision DEF carry, digit
<1>highColumn. hi = 65536 * carry(hi) + digit(hi) /\ digit(hi) \in ConfiguredLimb
    BY <1>hi, ConfiguredColumnDivision DEF carry, digit
<1>actual. WideAdd(a, b) = <<"__SwiftTLA_UTF8_V1__INT64", top, digit(hi), digit(mid), digit(lo)>>
    BY DEF WideAdd, top, hi, mid, lo, digit
<1> DEFINE lowTotal == 65536 * (a[4] + b[4]) + lo
           middleTotal == 65536 * (65536 * (a[3] + b[3]) + mid) + digit(lo)
           highTotal == 65536 * (65536 * (65536 * (a[2] + b[2]) + hi) + digit(mid)) + digit(lo)
           lower == (digit(hi) * 65536 + digit(mid)) * 65536 + digit(lo)
<1>ints. /\ lo \in Int /\ mid \in Int /\ hi \in Int /\ top \in Int
          /\ carry(lo) \in Int /\ carry(mid) \in Int /\ carry(hi) \in Int
          /\ digit(lo) \in Int /\ digit(mid) \in Int /\ digit(hi) \in Int
          /\ \A i \in 2..5 : a[i] \in Int /\ b[i] \in Int
    BY <1>typed, <1>lo, <1>mid, <1>hi, <1>top, <1>lowColumn, <1>midColumn, <1>highColumn, SMT
        DEF carry, ConfiguredLimb, ConfiguredHigh
<1>first. ConfiguredDecode(a) + ConfiguredDecode(b)
    = ((a[2] + b[2]) * 65536 + a[3] + b[3]) * 4294967296 + lowTotal
    BY ONLY <1>ints, SMT DEF ConfiguredDecode, lowTotal, lo
<1>second. lowTotal = mid * 65536 + digit(lo)
    BY ONLY <1>ints, <1>lowColumn, SMT DEF lowTotal, mid, carry
<1>third. middleTotal = (hi * 65536 + digit(mid)) * 65536 + digit(lo)
    BY ONLY <1>ints, <1>midColumn, SMT DEF middleTotal, hi, carry
<1>fourth. highTotal = top * 281474976710656 + lower
    BY ONLY <1>ints, <1>highColumn, SMT DEF highTotal, top, lower, carry
<1>columns. (a[3] + b[3]) * 4294967296 + lowTotal = middleTotal
    BY ONLY <1>ints, <1>second, SMT DEF middleTotal
<1>integerSum. ConfiguredDecode(a) + ConfiguredDecode(b) = highTotal
    BY ONLY <1>ints, <1>first, <1>columns, <1>third, SMT DEF highTotal
<1>decoded. ConfiguredDecode(WideAdd(a, b)) = top * 281474976710656 + lower
    BY ONLY <1>actual, <1>ints, SMT DEF ConfiguredDecode, lower
<1>sum. ConfiguredDecode(WideAdd(a, b)) = ConfiguredDecode(a) + ConfiguredDecode(b)
    BY ONLY <1>decoded, <1>integerSum, <1>fourth
<1>guard. WideCanAdd(a, b) <=> top \in ConfiguredHigh
    BY <1>actual, <1>top, SMT DEF WideCanAdd, ConfiguredHigh
<1>lower. lower \in Int /\ 0 <= lower /\ lower < 281474976710656
    BY ONLY <1>ints, <1>lowColumn, <1>midColumn, <1>highColumn, SMT DEF lower, ConfiguredLimb
<1>bounds. ConfiguredDecode(WideAdd(a, b)) \in ConfiguredSigned <=> top \in ConfiguredHigh
    <2>limb. top * 281474976710656 + lower \in ConfiguredSigned <=> top \in ConfiguredHigh
        BY ONLY <1>top, <1>lower, ConfiguredBoundsFromHighLimb
    <2> QED BY ONLY <1>decoded, <2>limb
<1>canonical. WideAdd(a, b) \in ConfiguredValues <=> top \in ConfiguredHigh
    BY <1>actual, <1>lowColumn, <1>midColumn, <1>highColumn, SMT DEF ConfiguredValues
<1> QED BY <1>sum, <1>guard, <1>bounds, <1>canonical

THEOREM ConfiguredDecodeIsInjective ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE ConfiguredDecode(a) = ConfiguredDecode(b) <=> a = b
BY SMT DEF ConfiguredDecode, ConfiguredValues, ConfiguredHigh, ConfiguredLimb


THEOREM ConfiguredEmittedLessRefinesSignedOrder ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE WideLess(a, b) <=> ConfiguredDecode(a) < ConfiguredDecode(b)
<1>typed. /\ a[2] \in ConfiguredHigh /\ b[2] \in ConfiguredHigh
          /\ a[3] \in ConfiguredLimb /\ b[3] \in ConfiguredLimb
          /\ a[4] \in ConfiguredLimb /\ b[4] \in ConfiguredLimb
          /\ a[5] \in ConfiguredLimb /\ b[5] \in ConfiguredLimb
    BY SMT DEF ConfiguredValues
<1>top. CASE a[2] # b[2]
    BY ONLY <1>typed, <1>top, SMT DEF WideLess, ConfiguredDecode, ConfiguredHigh, ConfiguredLimb
<1>hi. CASE a[2] = b[2] /\ a[3] # b[3]
    <2>read. WideLess(a, b) <=> a[3] < b[3]
        BY ONLY <1>hi, SMT DEF WideLess
    <2> DEFINE left == a[4] * 65536 + a[5]
               right == b[4] * 65536 + b[5]
    <2>range. /\ left \in Int /\ 0 <= left /\ left < 4294967296
              /\ right \in Int /\ 0 <= right /\ right < 4294967296
        BY ONLY <1>typed, SMT DEF left, right, ConfiguredLimb
    <2>difference. ConfiguredDecode(a) - ConfiguredDecode(b) =
                    (a[3] - b[3]) * 4294967296 + left - right
        BY ONLY <1>hi, <1>typed, SMT DEF ConfiguredDecode, ConfiguredHigh, ConfiguredLimb, left, right
    <2>integer. ConfiguredDecode(a) \in Int /\ ConfiguredDecode(b) \in Int
        BY ONLY <1>typed, SMT DEF ConfiguredDecode, ConfiguredHigh, ConfiguredLimb
    <2>less. CASE a[3] < b[3]
        <3>delta. a[3] - b[3] <= -1
            BY ONLY <1>typed, <2>less, SMT DEF ConfiguredLimb
        <3>. QED BY ONLY <2>read, <2>less, <3>delta, <2>range, <2>difference, <2>integer, <1>typed, SMT DEF ConfiguredLimb
    <2>more. CASE b[3] < a[3]
        <3>delta. 1 <= a[3] - b[3]
            BY ONLY <1>typed, <2>more, SMT DEF ConfiguredLimb
        <3>. QED BY ONLY <2>read, <2>more, <3>delta, <2>range, <2>difference, <2>integer, <1>typed, SMT DEF ConfiguredLimb
    <2>. QED BY ONLY <1>hi, <1>typed, <2>less, <2>more, SMT DEF ConfiguredLimb
<1>mid. CASE a[2] = b[2] /\ a[3] = b[3] /\ a[4] # b[4]
    BY ONLY <1>typed, <1>mid, SMT DEF WideLess, ConfiguredDecode, ConfiguredHigh, ConfiguredLimb
<1>lo. CASE a[2] = b[2] /\ a[3] = b[3] /\ a[4] = b[4]
    BY ONLY <1>typed, <1>lo, SMT DEF WideLess, ConfiguredDecode, ConfiguredHigh, ConfiguredLimb
<1> QED BY <1>top, <1>hi, <1>mid, <1>lo, SMT

THEOREM ConfiguredEmittedRangeTestsCanonicalLimbs ==
    ASSUME NEW value \in STRING \X Int \X Int \X Int \X Int
    PROVE WideInRange(value) <=> value \in ConfiguredValues
<1>tuple. value = <<value[1], value[2], value[3], value[4], value[5]>>
    BY SMT
<1>length. WideSeq!Len(value) = 5
    BY ONLY <1>tuple, SMT
<1>typed. \A i \in 2..5 : value[i] \in Int
    BY SMT
<1>. QED BY ONLY <1>tuple, <1>length, <1>typed, SMT
    DEF ConfiguredValues, ConfiguredHigh, ConfiguredLimb, WideInRange

THEOREM ConfiguredEmittedNonStrictOrderRefinesSignedOrder ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE /\ (WideLessEqual(a, b) <=> ConfiguredDecode(a) <= ConfiguredDecode(b))
          /\ (WideGreater(a, b) <=> ConfiguredDecode(a) > ConfiguredDecode(b))
          /\ (WideGreaterEqual(a, b) <=> ConfiguredDecode(a) >= ConfiguredDecode(b))
<1>values. ConfiguredDecode(a) \in Int /\ ConfiguredDecode(b) \in Int
    BY SMT DEF ConfiguredValues, ConfiguredDecode, ConfiguredHigh, ConfiguredLimb
<1>forward. WideLess(a, b) <=> ConfiguredDecode(a) < ConfiguredDecode(b)
    BY ConfiguredEmittedLessRefinesSignedOrder
<1>backward. WideLess(b, a) <=> ConfiguredDecode(b) < ConfiguredDecode(a)
    BY ConfiguredEmittedLessRefinesSignedOrder
<1>. QED BY ONLY <1>values, <1>forward, <1>backward, SMT DEF WideLessEqual, WideGreater, WideGreaterEqual

THEOREM ConfiguredPhysicalAdditionUsesItsAuthoredOperands ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues,
           NEW left \in Int, NEW right \in Int,
           ConfiguredDecode(a) = left, ConfiguredDecode(b) = right
    PROVE /\ (WideCanAdd(a, b) =>
                /\ WideAdd(a, b) \in ConfiguredValues
                /\ ConfiguredDecode(WideAdd(a, b)) = left + right)
          /\ (~WideCanAdd(a, b) =>
                /\ left + right \notin ConfiguredSigned
                /\ [i \in 1..2 |-> ConfiguredDecode(<<a, b>>[i])] = <<left, right>>)
<1>addition. /\ ConfiguredDecode(WideAdd(a, b)) = left + right
              /\ (WideCanAdd(a, b) <=> left + right \in ConfiguredSigned)
              /\ (WideCanAdd(a, b) <=> WideAdd(a, b) \in ConfiguredValues)
    BY ConfiguredEmittedAddRefinesSignedAddition, SMT
<1>operands. [i \in 1..2 |-> ConfiguredDecode(<<a, b>>[i])] = <<left, right>>
    BY SMT
<1>. QED BY ONLY <1>addition, <1>operands

ConfiguredPhysicalAdd(a, b) == WideAdd(a, b)
ConfiguredPhysicalCanAdd(a, b) == WideCanAdd(a, b)

THEOREM ConfiguredPhysicalAddRefinesSignedAddition ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE /\ ConfiguredDecode(ConfiguredPhysicalAdd(a, b)) = ConfiguredDecode(a) + ConfiguredDecode(b)
          /\ (ConfiguredPhysicalCanAdd(a, b) <=> ConfiguredDecode(a) + ConfiguredDecode(b) \in ConfiguredSigned)
          /\ (ConfiguredPhysicalCanAdd(a, b) <=> ConfiguredPhysicalAdd(a, b) \in ConfiguredValues)
BY ConfiguredEmittedAddRefinesSignedAddition DEF ConfiguredPhysicalAdd, ConfiguredPhysicalCanAdd

ConfiguredPhysicalLess(a, b) == WideLess(a, b)
ConfiguredPhysicalInRange(value) == WideInRange(value)

THEOREM ConfiguredPhysicalLessReadsDecodedValues ==
    ASSUME NEW a \in ConfiguredValues, NEW b \in ConfiguredValues
    PROVE ConfiguredPhysicalLess(a, b) <=> ConfiguredDecode(a) < ConfiguredDecode(b)
BY ConfiguredEmittedLessRefinesSignedOrder DEF ConfiguredPhysicalLess

THEOREM ConfiguredPhysicalRangeTestsCanonicalLimbs ==
    ASSUME NEW value \in STRING \X Int \X Int \X Int \X Int
    PROVE ConfiguredPhysicalInRange(value) <=> value \in ConfiguredValues
BY ConfiguredEmittedRangeTestsCanonicalLimbs DEF ConfiguredPhysicalInRange
