---- MODULE RoomG_C_PingOnce ----
EXTENDS RoomDef_C_PingOnce
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
