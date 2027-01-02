---- MODULE PortRefinesOriginal ----
\* Runs the Swift port's export; checks every behaviour is one of the original's. Same names and shapes: no map.
EXTENDS Port
O == INSTANCE APHourClock2
OriginalSpec == O!HC2
SameEnabled == (ENABLED Next) <=> (ENABLED O!HCnxt2)
SameClaims == (HCini <=> O!HCini)
SameActions == [][(HCnxt2 <=> O!HCnxt2)]_<<hr>>
====
