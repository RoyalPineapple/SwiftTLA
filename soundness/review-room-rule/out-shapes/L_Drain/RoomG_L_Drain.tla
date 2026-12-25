---- MODULE RoomG_L_Drain ----
EXTENDS RoomDef_L_Drain
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
