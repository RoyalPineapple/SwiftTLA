---- MODULE RoomG_L_Ping ----
EXTENDS RoomDef_L_Ping
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
