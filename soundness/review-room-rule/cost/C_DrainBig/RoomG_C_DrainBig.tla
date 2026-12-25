---- MODULE RoomG_C_DrainBig ----
EXTENDS RoomDef_C_DrainBig
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
