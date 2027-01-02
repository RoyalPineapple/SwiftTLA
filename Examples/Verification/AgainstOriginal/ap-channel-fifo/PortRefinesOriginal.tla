---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port, TLC
O == INSTANCE APChannel
ASSUME PrintT(<<"SameConstants", [Data |-> Data]>>) /\ PrintT("SameConstantsEnd")
OriginalSpec == O!Spec
SameEnabled == (ENABLED Next) <=> (ENABLED O!Next)
SameClaims == (TypeInvariant <=> O!TypeInvariant)
SameActions == [][(Rcv <=> O!Rcv) /\ (\A p \in Data : Send(p) <=> O!Send(p))]_<<chan>>
====
