---- MODULE RoomG_C_Target ----
EXTENDS RoomDef_C_Target
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
