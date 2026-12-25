---- MODULE RoomG_C_BusyForever ----
EXTENDS RoomDef_C_BusyForever
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
