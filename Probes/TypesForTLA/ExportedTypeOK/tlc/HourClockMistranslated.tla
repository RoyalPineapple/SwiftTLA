---- MODULE HourClockMistranslated ----
\* The same model with a translation bug in the rendered step: the "+ 1" is lost. The model declares
\* no invariant of its own, so without TypeOK TLC reports success here (13 states).
\* Expected with TypeOK: TLC reports "Invariant TypeOK is violated" at hour = 0, after one tick from 12.
EXTENDS Integers

VARIABLE hour

TypeOK ==
  /\ hour \in 1..12

Init == hour \in 1..12
tick == hour' = hour % 12
Next == tick
Spec == Init /\ [][Next]_hour
====
