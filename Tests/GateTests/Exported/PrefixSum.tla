---- MODULE PrefixSum ----
EXTENDS Integers, Sequences, TLC

VARIABLES entries, sum

vars == <<entries, sum>>

RECURSIVE sum_function(_, _)

sum_function(count, current_entries) == IF count = 0 THEN 0 ELSE current_entries[count - 1 + 1] + (IF count > 0 THEN sum_function(count - 1, current_entries) ELSE Assert(FALSE, "No progress in sum_function"))

RECURSIVE sum_function_defined(_, _)

sum_function_defined(count, current_entries) == count = 0 \/ (count - 1 \in 0..Len(current_entries) - 1 /\ (IF count > 0 THEN sum_function_defined(count - 1, current_entries) ELSE FALSE))

sum_function2(first) == IF first THEN 1 ELSE 2

Init ==
    /\ entries = <<2, 3>>
    /\ sum = 5

add ==
    /\ Len(entries) < 4
    /\ entries' = Append(entries, sum_function2(Len(entries) = 2))
    /\ sum' = sum_function(Len(Append(entries, sum_function2(Len(entries) = 2))), Append(entries, sum_function2(Len(entries) = 2)))

add_defined == Len(entries) < 4 => sum_function_defined(Len(Append(entries, sum_function2(Len(entries) = 2))), Append(entries, sum_function2(Len(entries) = 2)))

Next == add

Spec == Init /\ [][Next]_vars

correct_defined == sum_function_defined(Len(entries), entries)

correct == sum = sum_function(Len(entries), entries) /\ (IF Len(entries) = 2 THEN sum = 5 ELSE IF Len(entries) = 3 THEN sum = 6 ELSE sum = 8)

TypeOK ==
    /\ entries \in Seq(Int)
    /\ sum \in Int
====
