---- MODULE RoomG_L_PingT ----
EXTENDS RoomDef_L_PingT
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
