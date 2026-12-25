---- MODULE RoomG_L_TriBig ----
EXTENDS RoomDef_L_TriBig
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
