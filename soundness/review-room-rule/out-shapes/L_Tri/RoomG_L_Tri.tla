---- MODULE RoomG_L_Tri ----
EXTENDS RoomDef_L_Tri
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
