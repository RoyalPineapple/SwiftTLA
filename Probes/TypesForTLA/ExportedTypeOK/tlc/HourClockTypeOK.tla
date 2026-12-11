---- MODULE HourClockTypeOK ----
\* HourClock as the export renders it, with the TypeOK the Swift type Bounded<1, 12> implies.
\* Expected: TLC finds 12 distinct states and no violation.
EXTENDS Integers

VARIABLE hour

TypeOK ==
  /\ hour \in 1..12

Init == hour \in 1..12
tick == hour' = (hour % 12) + 1
Next == tick
Spec == Init /\ [][Next]_hour
====
