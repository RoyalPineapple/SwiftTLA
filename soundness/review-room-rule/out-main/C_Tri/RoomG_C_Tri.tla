---- MODULE RoomG_C_Tri ----
EXTENDS RoomDef_C_Tri
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
