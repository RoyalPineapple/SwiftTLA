---- MODULE RoomG_O_PingT ----
EXTENDS RoomDef_O_PingT
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
