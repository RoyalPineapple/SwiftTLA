---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS MCDisruptor_SPMC, DisruptorMap, TLC
CONSTANTS NULL_1, w, r1, r2, r3   \* the port's own names for model values
PRing == RingToPort(ringbuffer, NULL)
PWriter == WritersToPort(pc, Writers)
PReader == ReadersToPort(pc, Readers)
P == INSTANCE Port WITH ringbuffer <- PRing, position_Writer <- PWriter, position_Reader <- PReader
ASSUME PrintT(<<"SameConstants", [MaxPublished |-> MaxPublished, NULL |-> NULL, Readers |-> Readers, Size |-> Size, Writers |-> Writers]>>) /\ PrintT("SameConstantsEnd")
\* TLC cannot work out ENABLED through a mapping, so the port's steps and its fairness are checked apart.
PortSafety == P!Init /\ [][P!Next]_P!vars
\* The port's weak fairness, read as in PortRefinesOriginal. The runner fails unless the export's Spec is still this one:
\* PortSpec: Spec == Init /\ [][Next]_vars /\ (\A reader \in Readers : WF_vars(BeginRead(reader) \/ EndRead(reader)))
\* A must be part of the running side's Next: a step outside it would read as never enabled.
PWF(A) == <>[](ENABLED (Next /\ <<A>>_P!vars)) => []<><<A>>_P!vars
PortFairness == \A t \in Readers : PWF(P!BeginRead(t) \/ P!EndRead(t))
RoundTrip == /\ RingToOriginal(PRing, NULL) = ringbuffer
             /\ PcToOriginal(PWriter, PReader) = pc
SameClaims == (P!NoDataRaces <=> NoDataRaces) /\ (P!stateConstraint <=> StateConstraint)
SameActions == [][ /\ \A t \in Writers : (P!BeginWrite(t) <=> BeginWrite(t)) /\ (P!EndWrite(t) <=> EndWrite(t))
                   /\ \A t \in Readers : (P!BeginRead(t) <=> BeginRead(t)) /\ (P!EndRead(t) <=> EndRead(t)) ]_vars
PortLiveliness == P!Liveliness
====
