---- MODULE RoomG_O_CPingT ----
EXTENDS RoomDef_O_CPingT
VARIABLE info
InitG == Init /\ info = Info
NextG == Next /\ info' = Info'
SpecG == InitG /\ [][NextG]_<<vars, info>>
====
