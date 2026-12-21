---- MODULE Readings ----
EXTENDS Integers, Sequences

VARIABLES entries, weights

RECURSIVE SwiftMapSum(_, _, _)

SwiftMapSum(d, s, n) == IF s = {} THEN n ELSE LET a == {i \in s : IF n < 0 THEN d[i] > 0 ELSE d[i] < 0} IN LET k == CHOOSE x \in (IF a = {} THEN s ELSE a) : TRUE IN SwiftMapSum(d, s \ {k}, n + d[k])

RECURSIVE SwiftFlatten(_)

SwiftFlatten(s) == IF s = <<>> THEN <<>> ELSE Head(s) \o SwiftFlatten(Tail(s))

vars == <<entries, weights>>

values == SwiftFlatten([i \in DOMAIN entries |-> LET entry == entries[i] IN IF entry.kind = "reading" /\ (LET value == entry.value IN value > 0) THEN LET value2 == entry.value IN <<value2>> ELSE <<>>])

values_defined == \A i \in DOMAIN entries : LET entry == entries[i] IN (entry.kind = "reading" => entry.kind = "reading") /\ (entry.kind = "reading" /\ (LET value == entry.value IN value > 0) => entry.kind = "reading")

RECURSIVE SwiftSequenceFold0(_, _)

SwiftSequenceFold0(items, seed) == IF Len(items) = 0 THEN seed ELSE LET each == items[0 + 1] IN LET each2 == SwiftSequenceFold0(SubSeq(items, 2, Len(items)), seed) IN each + each2

RECURSIVE SwiftSequenceFold0_defined(_, _)

SwiftSequenceFold0_defined(items, seed) == Len(items) = 0 \/ (0 \in 0..Len(items) - 1 /\ (LET each == items[0 + 1] IN SwiftSequenceFold0_defined(SubSeq(items, 2, Len(items)), seed)))

RECURSIVE SwiftSequenceFold1(_, _)

SwiftSequenceFold1(items, seed) == IF Len(items) = 0 THEN seed ELSE LET each3 == items[0 + 1] IN LET each4 == SwiftSequenceFold1(SubSeq(items, 2, Len(items)), seed) IN each3 * each4

RECURSIVE SwiftSequenceFold1_defined(_, _)

SwiftSequenceFold1_defined(items, seed) == Len(items) = 0 \/ (0 \in 0..Len(items) - 1 /\ (LET each3 == items[0 + 1] IN SwiftSequenceFold1_defined(SubSeq(items, 2, Len(items)), seed)))

Init ==
    /\ entries = <<>>
    /\ weights = (LET repeated == 2 IN [key \in {1, 2} |-> repeated])

record ==
    /\ Len(entries) = 0
    /\ entries' = <<[kind |-> "reading", value |-> 2], [kind |-> "idle"], [kind |-> "reading", value |-> 0], [kind |-> "reading", value |-> 2], [kind |-> "reading", value |-> 3]>>
    /\ UNCHANGED weights

Next == record

Spec == Init /\ [][Next]_vars

extracted_defined == Len(entries) = 0 \/ (values_defined /\ (values = <<2, 2, 3>> => values_defined /\ SwiftSequenceFold0_defined(values, 0) /\ {1, 2} \subseteq DOMAIN weights))

extracted == IF Len(entries) = 0 THEN TRUE ELSE values = <<2, 2, 3>> /\ SwiftSequenceFold0(values, 0) = SwiftMapSum(weights, {1, 2}, 0) + 3

product_defined == values_defined /\ SwiftSequenceFold1_defined(values, 1)

product == SwiftSequenceFold1(values, 1) = (IF Len(entries) = 0 THEN 1 ELSE 12)

TypeOK ==
    /\ DOMAIN entries = 1..Len(entries) /\ (\A position \in DOMAIN entries : IF entries[position].kind = "reading" THEN DOMAIN entries[position] = {"kind", "value"} /\ entries[position].value \in Int ELSE IF entries[position].kind = "idle" THEN DOMAIN entries[position] = {"kind"} ELSE FALSE)
    /\ \A key2 \in DOMAIN weights : key2 \in Int /\ weights[key2] \in Int
====
