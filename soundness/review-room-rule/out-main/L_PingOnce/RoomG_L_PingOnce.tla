---- MODULE RoomG_L_PingOnce ----
EXTENDS RoomDef_L_PingOnce
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
