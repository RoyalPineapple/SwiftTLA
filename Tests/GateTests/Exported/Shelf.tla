---- MODULE Shelf ----
EXTENDS FiniteSets, Integers, Sequences, TLC

CONSTANT None

VARIABLES row, lent, marked

SwiftAbs(n) == IF n < 0 THEN -n ELSE n

SwiftMin(s) == CHOOSE x \in s : \A y \in s : x <= y

SwiftMax(s) == CHOOSE x \in s : \A y \in s : x >= y

SwiftReversed(s) == [i \in 1..Len(s) |-> s[(Len(s) + 1) - i]]

SwiftRemovingKey(d, k) == [x \in DOMAIN d \ {k} |-> d[x]]

books == 1..3

vars == <<row, lent, marked>>

onShelf == {row[i] : i \in DOMAIN row}

newest == IF onShelf = {} THEN None ELSE SwiftMax(onShelf)

newest_defined == onShelf = {} \/ onShelf /= {}

spread == IF Len(row) = 0 THEN 0 ELSE SwiftAbs(SwiftMin({row[i] : i \in DOMAIN row}) - SwiftMax({row[i] : i \in DOMAIN row}))

spread_defined == Len(row) = 0 \/ ({row[i] : i \in DOMAIN row} /= {} /\ {row[i] : i \in DOMAIN row} /= {})

mirror == SwiftReversed(row)

Init ==
    /\ row = <<>>
    /\ lent = <<>>
    /\ marked = {}

shelve(book, position) ==
    /\ ~book \in {row[i] : i \in DOMAIN row} /\ book \notin DOMAIN lent /\ position <= Len(row)
    /\ row' = SubSeq(row, 1, position) \o <<book>> \o SubSeq(row, position + 1, Len(row))
    /\ marked' = (marked \ {book}) \union ({book} \ marked)
    /\ UNCHANGED lent

shelve_defined == \A book \in books : \A position \in 0..2 : ~book \in {row[i] : i \in DOMAIN row} /\ book \notin DOMAIN lent /\ position <= Len(row) => position \in 0..Len(row)

lend(position, reader) ==
    /\ row' = SubSeq(row, 1, position) \o SubSeq(row, position + 2, Len(row))
    /\ lent' = row[position + 1] :> reader @@ lent
    /\ UNCHANGED marked

lend_defined == 0 <= Len(row) /\ (\A position \in 0..Len(row) - 1 : \A reader \in 1..2 : position \in 0..Len(row) - 1 /\ position \in 0..Len(row) - 1)

giveBack(book) ==
    /\ row' = SubSeq(row, 1, IF 1 <= Len(row) THEN 1 ELSE Len(row)) \o <<book>> \o SubSeq(row, IF (IF Len(row) - 1 >= 0 THEN Len(row) - 1 ELSE 0) <= Len(row) THEN Len(row) - (IF Len(row) - 1 >= 0 THEN Len(row) - 1 ELSE 0) + 1 ELSE 1, Len(row))
    /\ lent' = SwiftRemovingKey(lent, book)
    /\ UNCHANGED marked

giveBack_defined == \A book \in DOMAIN lent : 1 >= 0 /\ (IF Len(row) - 1 >= 0 THEN Len(row) - 1 ELSE 0) >= 0

forget(book) ==
    /\ lent' = SwiftRemovingKey(lent, book)
    /\ UNCHANGED <<row, marked>>

trim ==
    /\ ~Len(row) = 0
    /\ row' = SubSeq(row, 1, Len(row) - 1)
    /\ UNCHANGED <<lent, marked>>

trim_defined == ~Len(row) = 0 => row /= <<>>

turn ==
    /\ Len(row) >= 2 /\ row[Len(row) - 1 + 1] < row[0 + 1]
    /\ row' = <<row[Len(row) - 1 + 1]>> \o SubSeq(row, 1, Len(row) - 1)
    /\ UNCHANGED <<lent, marked>>

turn_defined == (Len(row) >= 2 => Len(row) - 1 \in 0..Len(row) - 1 /\ 0 \in 0..Len(row) - 1) /\ (Len(row) >= 2 /\ row[Len(row) - 1 + 1] < row[0 + 1] => Len(row) - 1 \in 0..Len(row) - 1)

Next ==
    \/ \E book \in books : \E position \in 0..2 : shelve(book, position)
    \/ \E position \in 0..Len(row) - 1 : \E reader \in 1..2 : lend(position, reader)
    \/ \E book \in DOMAIN lent : giveBack(book)
    \/ \E book \in books : forget(book)
    \/ trim
    \/ turn

Spec == Init /\ [][Next]_vars

noBookTwice == Cardinality(onShelf) = Len(row) /\ onShelf \intersect DOMAIN lent = {}

endsAreWithinExtremes_defined == Len(row) = 0 \/ (0 \in 0..Len(row) - 1 /\ Len(row) - 1 \in 0..Len(row) - 1 /\ {row[i] : i \in DOMAIN row} /= {} /\ ((IF row[0 + 1] <= row[Len(row) - 1 + 1] THEN row[0 + 1] ELSE row[Len(row) - 1 + 1]) >= SwiftMin({row[i] : i \in DOMAIN row}) => 0 \in 0..Len(row) - 1 /\ Len(row) - 1 \in 0..Len(row) - 1 /\ (newest_defined /\ newest /= None)))

endsAreWithinExtremes == IF Len(row) = 0 THEN TRUE ELSE (IF row[0 + 1] <= row[Len(row) - 1 + 1] THEN row[0 + 1] ELSE row[Len(row) - 1 + 1]) >= SwiftMin({row[i] : i \in DOMAIN row}) /\ (IF row[0 + 1] >= row[Len(row) - 1 + 1] THEN row[0 + 1] ELSE row[Len(row) - 1 + 1]) <= newest

mirrorIsTheRowBackwards_defined == Len(mirror) = Len(row) => 0 <= Len(row) /\ (\A each \in 0..Len(row) - 1 : each \in 0..Len(mirror) - 1 /\ Len(row) - 1 - each \in 0..Len(row) - 1)

mirrorIsTheRowBackwards == Len(mirror) = Len(row) /\ (\A each \in 0..Len(row) - 1 : mirror[each + 1] = row[Len(row) - 1 - each + 1])

spreadIsSmall_defined == spread_defined

spreadIsSmall == spread <= 2 /\ marked \subseteq books

TypeOK ==
    /\ row \in Seq(Int)
    /\ \A key \in DOMAIN lent : key \in Int /\ lent[key] \in Int
    /\ marked \in SUBSET Int
====
