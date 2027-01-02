---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS MCDisruptor_SPMC, DisruptorMap
CONSTANTS NULL_1, w, r1, r2, r3   \* the port's own names for model values
PRing == RingToPort(ringbuffer, NULL)
PWriter == WritersToPort(pc, Writers)
PReader == ReadersToPort(pc, Readers)
P == INSTANCE Port WITH ringbuffer <- PRing, position_Writer <- PWriter, position_Reader <- PReader
PortSafety == P!Init /\ [][P!Next]_P!vars
RoundTrip == /\ RingToOriginal(PRing, NULL) = ringbuffer
             /\ PcToOriginal(PWriter, PReader) = pc
SameClaims == (P!NoDataRaces <=> NoDataRaces) /\ (P!stateConstraint <=> StateConstraint)
SameActions == [][ /\ \A t \in Writers : (P!BeginWrite(t) <=> BeginWrite(t)) /\ (P!EndWrite(t) <=> EndWrite(t))
                   /\ \A t \in Readers : (P!BeginRead(t) <=> BeginRead(t)) /\ (P!EndRead(t) <=> EndRead(t)) ]_vars
PortLiveliness == P!Liveliness
====
