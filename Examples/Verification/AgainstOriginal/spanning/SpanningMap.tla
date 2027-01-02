---- MODULE SpanningMap ----
\* The Swift port keeps a message as a record, a parent as an enum case and the neighbours as a
\* function; the original keeps <<sender, receiver>> tuples, a bare number or NoPrnt, and a set of pairs.
\* Both directions are written out; TLC checks that each undoes the other on every reachable state.

ParentToOriginal(p, noPrnt) == IF p.tag = "none" THEN noPrnt ELSE p.values[1]
ParentToPort(p, noPrnt) == IF p = noPrnt THEN [tag |-> "none"] ELSE [tag |-> "node", values |-> <<p>>]

MessageToOriginal(m) == <<m.sender, m.receiver>>
MessageToPort(m) == [sender |-> m[1], receiver |-> m[2]]

NeighborsToOriginal(neighbors) == UNION {{<<i, j>> : j \in neighbors[i]} : i \in DOMAIN neighbors}
NeighborsToPort(nbrs, procs) == [i \in procs |-> {j \in procs : <<i, j>> \in nbrs}]
====
