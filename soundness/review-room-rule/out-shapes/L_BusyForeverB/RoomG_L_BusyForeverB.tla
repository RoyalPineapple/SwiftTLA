---- MODULE RoomG_L_BusyForeverB ----
EXTENDS RoomDef_L_BusyForeverB
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
