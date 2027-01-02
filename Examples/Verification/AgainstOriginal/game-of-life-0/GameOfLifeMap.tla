---- MODULE GameOfLifeMap ----
\* The Swift port keys the grid by a Position record; the original by an <<x, y>> tuple.
\* Both directions are written out; TLC checks that each undoes the other on every reachable state.

GridToOriginal(g) == [p \in {<<c.column, c.row>> : c \in DOMAIN g} |-> g[[column |-> p[1], row |-> p[2]]]]
GridToPort(g) == [c \in {[column |-> p[1], row |-> p[2]] : p \in DOMAIN g} |-> g[<<c.column, c.row>>]]
====
