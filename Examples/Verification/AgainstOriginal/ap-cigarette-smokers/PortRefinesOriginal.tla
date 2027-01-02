---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE APCigaretteSmokers
ASSUME PrintT(<<"SameConstants", [Ingredients |-> Ingredients, Offers |-> Offers]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeOK <=> O!TypeOK) /\ (AtMostOne <=> O!AtMostOne)
SameActions == [][(startSmoking <=> O!startSmoking) /\ (stopSmoking <=> O!stopSmoking)]_<<dealer, smokers>>
====
