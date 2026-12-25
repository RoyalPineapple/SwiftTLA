---- MODULE RoomG_L_BusyForever ----
EXTENDS RoomDef_L_BusyForever
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
