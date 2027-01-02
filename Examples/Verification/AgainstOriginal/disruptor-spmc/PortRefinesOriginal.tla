---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, DisruptorMap, TLC
ORing == RingToOriginal(ringbuffer, NULL)
OPc == PcToOriginal(position_Writer, position_Reader)
O == INSTANCE MCDisruptor_SPMC WITH ringbuffer <- ORing, pc <- OPc
ASSUME PrintT(<<"SameConstants", [MaxPublished |-> MaxPublished, NULL |-> NULL, Readers |-> Readers, Size |-> Size, Writers |-> Writers]>>) /\ PrintT("SameConstantsEnd")
\* TLC cannot work out ENABLED through a mapping, so the original's steps and its fairness are checked apart.
OriginalSafety == O!Init /\ [][O!Next]_O!vars
\* The original's weak fairness, with "the original's step is enabled" read as "some port step is that step". The two
\* agree on every reachable state because OriginalRefinesPort shows each original step is a port step.
\* A must be part of the running side's Next: a step outside it would read as never enabled.
OWF(A) == <>[](ENABLED (Next /\ <<A>>_O!vars)) => []<><<A>>_O!vars
OriginalFairness == \A t \in Readers : OWF(O!BeginRead(t)) /\ OWF(O!EndRead(t))
RoundTrip == /\ RingToPort(ORing, NULL) = ringbuffer
             /\ WritersToPort(OPc, Writers) = position_Writer /\ ReadersToPort(OPc, Readers) = position_Reader
SameClaims == (NoDataRaces <=> O!NoDataRaces) /\ (stateConstraint <=> O!StateConstraint)
SameActions == [][ /\ \A t \in Writers : (BeginWrite(t) <=> O!BeginWrite(t)) /\ (EndWrite(t) <=> O!EndWrite(t))
                   /\ \A t \in Readers : (BeginRead(t) <=> O!BeginRead(t)) /\ (EndRead(t) <=> O!EndRead(t)) ]_vars
OriginalLiveliness == O!Liveliness
====
