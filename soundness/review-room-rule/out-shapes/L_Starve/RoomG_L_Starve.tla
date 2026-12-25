---- MODULE RoomG_L_Starve ----
EXTENDS RoomDef_L_Starve
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
