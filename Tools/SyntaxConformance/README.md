# Formal syntax conformance

This stand-alone SwiftPM test package resolves the syntax products at the revision in
`Package.resolved`. It doesn't import SwiftTLA. Run it from this directory.

Set `SWIFTTLA_SYNTAX_FIXTURES` to an absolute path containing the retained
`generated/` and `pluscal/` bundles. Verify their original SHA-256 manifest first.
Set `SWIFTTLA_SYNTAX_EXPORTS` to an absolute directory containing one fresh
`oracle export` directory per registered case to include current compiler output.

```sh
(cd "$SWIFTTLA_SYNTAX_FIXTURES" && shasum -a 256 -c SHA256SUMS)
../../scripts/local-validation.sh swiftpm-test CorpusSyntaxTests 4
```

The tests distinguish a complete strict parse from preservation of opaque text in
document mode. They require both modes to retain the bytes, inspect named instance
substitutions and the order of failure operands, and check six PlusCal overlays.
CFG files are separate controls. An empty configuration is meaningful for the two
assumption-only cases. A parsed translation still requires the official translator
and independent SANY and TLC checks.
