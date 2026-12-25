---- MODULE RoomG_L_Cond ----
EXTENDS RoomDef_L_Cond
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
