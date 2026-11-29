---- MODULE MCEWD687aStock ----
EXTENDS MCEWD687a

\* The published Graphs module also defines finite graph connectivity.
\* Bind it for stock TLC, which cannot enumerate the unbounded Path set.
MCConnected(m, n, G) == ConnectionsIn(G)[m, n]

=============================================================================
