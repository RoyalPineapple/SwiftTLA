# TLAPlusSyntax conformance

This development package uses a clean local TLAPlusSyntax checkout at
`82f80683ef54df42077b283c3c3b6deb9d51a60d`. The SwiftTLA product package has
no dependency on this test package.

Use the retained corpus described by the
[syntax conformance handoff](</Users/alex/Development/SwiftTLA-next/.context/syntax-conformance-handoff.md>).
Verify its 20 modules and seven CFG controls against the retained checksums.

```sh
export TLA_PLUS_SYNTAX_PATH=/Users/alex/Development/SwiftTLA-next/.context/train6-syntax/TLAPlusSyntax
export SWIFTTLA_SYNTAX_FIXTURES=/Users/alex/Development/SwiftTLA-next/.context/syntax-conformance
test "$(git -C "$TLA_PLUS_SYNTAX_PATH" rev-parse HEAD)" = 82f80683ef54df42077b283c3c3b6deb9d51a60d
test -z "$(git -C "$TLA_PLUS_SYNTAX_PATH" status --porcelain)"
(cd "$SWIFTTLA_SYNTAX_FIXTURES" && shasum -a 256 -c SHA256SUMS)
```

From the SwiftTLA checkout containing this package, run the focused suite
through the existing host guard. The empty `Package.resolved` records the
absence of remote dependencies and supplies the guard's cache input.

```sh
cd Tools/SyntaxConformance
../../scripts/local-validation.sh swiftpm-test CorpusSyntaxTests
```

Set `SWIFTTLA_SYNTAX_EXPORTS` to an absolute directory containing 186 fresh
`oracle export` case directories to include the full export inventory. Each
case needs its root CFG, matching TLA+ module and any staged dependencies.
Record the exporter revision with the test log.

Each `[syntax]` line identifies the file and reports strict completion,
typed document parsing, byte fidelity and diagnostic codes with UTF-8 offsets.
The corpus requires a complete strict module and a typed document module per
TLA+ file. The six retained PlusCal roots also require their named algorithm
and translation region. A separate prose control exercises document recovery.

The CFGs remain independent controls. All seven retained CFGs have content.
The fresh inventory expects zero-byte CFG files for `dag-consensus-blockdagtest/BlockDagTest.cfg`
and `print-values-0/PrintValues.cfg`. Every other fresh CFG must have content.

The focused clock checks inspect the ordered `EXTENDS` list, named
`INSTANCE`, substitution target and value, qualified reference and ordered
overflow operands. The substitution control changes the actual retained
`hr <- (hr)` to `hr <- (0)` in memory. Both parse, and only the original
matches the independently specified binding. The coverage report records
syntax support. Semantic acceptance still needs independent SANY and TLC
evidence.
