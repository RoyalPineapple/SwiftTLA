---- MODULE OriginalRefinesPort ----
\* Runs the original; checks every behaviour is one of the Swift port's. Same names and shapes: no map.
EXTENDS APCigaretteSmokers, TLC
CONSTANTS matches, paper, tobacco
P == INSTANCE Port
ASSUME PrintT(<<"SameConstants", [Ingredients |-> Ingredients, Offers |-> Offers]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == Spec
PortSpec == P!Spec
SameEnabled == (ENABLED P!Next) <=> (ENABLED Next)
SameClaims == (P!TypeOK <=> TypeOK) /\ (P!AtMostOne <=> AtMostOne)
SameActions == [][(P!startSmoking <=> startSmoking) /\ (P!stopSmoking <=> stopSmoking)]_<<dealer, smokers>>
====
