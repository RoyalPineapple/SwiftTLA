---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's.
EXTENDS Chameneos, ChameneosMap, TLC
CONSTANTS Faded_, MeetingPlaceEmpty_   \* the port's own model values
PChameneoses == [i \in DOMAIN chameneoses |-> CreatureToPort(chameneoses[i], Faded)]
PMeetingPlace == PlaceToPort(meetingPlace, MeetingPlaceEmpty)
P == INSTANCE Port WITH chameneoses <- PChameneoses, meetingPlace <- PMeetingPlace
ASSUME PrintT(<<"SameConstants", [Faded |-> Faded, M |-> M, MeetingPlaceEmpty |-> MeetingPlaceEmpty, N |-> N]>>) /\ PrintT("SameConstantsEnd")
PortSpec == P!Spec
RoundTrip == /\ [i \in DOMAIN PChameneoses |-> CreatureToOriginal(PChameneoses[i], Faded)] = chameneoses
             /\ PlaceToOriginal(PMeetingPlace, MeetingPlaceEmpty) = meetingPlace
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!SumMet <=> SumMet)
====
