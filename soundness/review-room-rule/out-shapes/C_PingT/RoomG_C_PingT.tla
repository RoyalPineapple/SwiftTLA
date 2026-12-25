---- MODULE RoomG_C_PingT ----
EXTENDS RoomDef_C_PingT
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
