---- MODULE RoomG_L_BusyOnce ----
EXTENDS RoomDef_L_BusyOnce
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
