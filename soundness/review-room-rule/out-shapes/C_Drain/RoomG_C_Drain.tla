---- MODULE RoomG_C_Drain ----
EXTENDS RoomDef_C_Drain
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
