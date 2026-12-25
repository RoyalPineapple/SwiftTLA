---- MODULE RoomG_C_Remove ----
EXTENDS RoomDef_C_Remove
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
