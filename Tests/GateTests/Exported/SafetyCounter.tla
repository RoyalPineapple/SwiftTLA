---- MODULE SafetyCounter ----
EXTENDS Integers

CONSTANT limit

VARIABLE count

Init == count = 0

tick ==
    /\ count < limit + 1
    /\ count' = count + 1

Next == tick

Spec == Init /\ [][Next]_count

asTally_target == INSTANCE Tally WITH limit <- limit + 1, count <- count

asTally_state == <<count>>

asTally == asTally_target!Init /\ [][asTally_target!Next]_asTally_state

TypeOK == count \in Int
====
