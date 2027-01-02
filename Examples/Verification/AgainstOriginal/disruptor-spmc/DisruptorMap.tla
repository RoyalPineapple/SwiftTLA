---- MODULE DisruptorMap ----
\* The Swift port tags a slot (empty, or written with a number) where the original stores NULL or the bare
\* number, and keeps one position per process kind, named by the next step, where the original keeps one
\* `pc` over every thread with the values "Advance" and "Access".

SlotToOriginal(s, null) == IF s.tag = "empty" THEN null ELSE s.values[1]
SlotToPort(s, null) == IF s = null THEN [tag |-> "empty"] ELSE [tag |-> "written", values |-> <<s>>]

RingToOriginal(rb, null) == [rb EXCEPT !.slots = [i \in DOMAIN rb.slots |-> SlotToOriginal(rb.slots[i], null)]]
RingToPort(rb, null) == [rb EXCEPT !.slots = [i \in DOMAIN rb.slots |-> SlotToPort(rb.slots[i], null)]]

PcToOriginal(writers, readers) ==
    [t \in DOMAIN writers \cup DOMAIN readers |->
        IF t \in DOMAIN writers THEN IF writers[t] = "BeginWrite" THEN "Advance" ELSE "Access"
        ELSE IF readers[t] = "BeginRead" THEN "Advance" ELSE "Access"]
WritersToPort(pc, writerSet) == [t \in writerSet |-> IF pc[t] = "Advance" THEN "BeginWrite" ELSE "EndWrite"]
ReadersToPort(pc, readerSet) == [t \in readerSet |-> IF pc[t] = "Advance" THEN "BeginRead" ELSE "EndRead"]
====
