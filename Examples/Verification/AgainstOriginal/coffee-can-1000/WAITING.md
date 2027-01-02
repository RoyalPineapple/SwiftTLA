# Not run in CI yet

The port's export starts `Init` with `validCans_defined(MaxBeanCount)`, a check that reads only constants but
quantifies over every can. `OriginalRefinesPort` checks the port's `Init` on each of the original's start states, so
that check runs once per state and the run takes hours instead of seconds. The validation workflow skips this folder
until the export writes such checks as an `ASSUME`. `scripts/check-against-original.sh` still runs it by hand.
