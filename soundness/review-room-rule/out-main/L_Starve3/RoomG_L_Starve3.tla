---- MODULE RoomG_L_Starve3 ----
EXTENDS RoomDef_L_Starve3
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
