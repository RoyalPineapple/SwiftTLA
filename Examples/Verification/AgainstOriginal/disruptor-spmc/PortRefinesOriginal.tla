---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, DisruptorMap
ORing == RingToOriginal(ringbuffer, NULL)
OPc == PcToOriginal(position_Writer, position_Reader)
O == INSTANCE MCDisruptor_SPMC WITH ringbuffer <- ORing, pc <- OPc
\* The original's configuration, in the port's constants.
ASSUME MaxPublished = 10 /\ Writers = {w} /\ Readers = {r1, r2, r3} /\ Size = 4
OriginalSafety == O!Init /\ [][O!Next]_O!vars
RoundTrip == /\ RingToPort(ORing, NULL) = ringbuffer
             /\ WritersToPort(OPc, Writers) = position_Writer /\ ReadersToPort(OPc, Readers) = position_Reader
SameClaims == (NoDataRaces <=> O!NoDataRaces) /\ (stateConstraint <=> O!StateConstraint)
SameActions == [][ /\ \A t \in Writers : (BeginWrite(t) <=> O!BeginWrite(t)) /\ (EndWrite(t) <=> O!EndWrite(t))
                   /\ \A t \in Readers : (BeginRead(t) <=> O!BeginRead(t)) /\ (EndRead(t) <=> O!EndRead(t)) ]_vars
OriginalLiveliness == O!Liveliness
====
