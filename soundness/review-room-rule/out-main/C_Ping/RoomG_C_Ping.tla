---- MODULE RoomG_C_Ping ----
EXTENDS RoomDef_C_Ping
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
