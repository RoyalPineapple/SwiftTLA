---- MODULE RoomG_C_Cond ----
EXTENDS RoomDef_C_Cond
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
