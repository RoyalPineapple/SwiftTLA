---- MODULE RoomG_C_Starve ----
EXTENDS RoomDef_C_Starve
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
