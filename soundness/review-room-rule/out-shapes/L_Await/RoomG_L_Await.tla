---- MODULE RoomG_L_Await ----
EXTENDS RoomDef_L_Await
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
