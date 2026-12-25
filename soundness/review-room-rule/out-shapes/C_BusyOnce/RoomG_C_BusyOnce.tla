---- MODULE RoomG_C_BusyOnce ----
EXTENDS RoomDef_C_BusyOnce
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
