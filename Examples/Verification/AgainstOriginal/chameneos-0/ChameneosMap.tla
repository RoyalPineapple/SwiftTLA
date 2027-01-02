---- MODULE ChameneosMap ----
\* The Swift port keeps a creature as a record with a tagged colour, and the meeting place as a tagged case; the
\* original keeps <<colour, meetings>> with Faded for a faded colour, and a creature's number or MeetingPlaceEmpty.
\* Both directions are written out; TLC checks that each undoes the other on every reachable state.

CreatureToOriginal(c, faded) ==
    <<IF c.color.tag = "faded" THEN faded ELSE c.color.values[1], c.meetings>>
CreatureToPort(c, faded) ==
    [color |-> IF c[1] = faded THEN [tag |-> "faded"] ELSE [tag |-> "colored", values |-> <<c[1]>>],
     meetings |-> c[2]]

PlaceToOriginal(p, empty) == IF p.tag = "vacant" THEN empty ELSE p.creature
PlaceToPort(p, empty) == IF p = empty THEN [tag |-> "vacant"] ELSE [tag |-> "waiting", creature |-> p]
====
