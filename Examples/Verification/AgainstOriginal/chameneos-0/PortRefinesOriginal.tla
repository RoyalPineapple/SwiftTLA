---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's.
EXTENDS Port, ChameneosMap, TLC
OChameneoses == [i \in DOMAIN chameneoses |-> CreatureToOriginal(chameneoses[i], Faded)]
OMeetingPlace == PlaceToOriginal(meetingPlace, MeetingPlaceEmpty)
\* The original picks Faded and MeetingPlaceEmpty with CHOOSE; its configuration makes them model values, as here.
OriginalFaded == Faded
OriginalEmpty == MeetingPlaceEmpty
O == INSTANCE Chameneos WITH chameneoses <- OChameneoses, meetingPlace <- OMeetingPlace
ASSUME PrintT(<<"SameConstants", [Faded |-> OriginalFaded, M |-> M, MeetingPlaceEmpty |-> OriginalEmpty, N |-> N]>>) /\ PrintT("SameConstantsEnd")
\* The original has no fairness, so its whole spec is compared.
OriginalSpec == O!Spec
RoundTrip == /\ [i \in DOMAIN OChameneoses |-> CreatureToPort(OChameneoses[i], Faded)] = chameneoses
             /\ PlaceToPort(OMeetingPlace, MeetingPlaceEmpty) = meetingPlace
SameClaims == (TypeOK <=> O!TypeOK) /\ (SumMet <=> O!SumMet)
====
