# SwiftTLA completion checklist

The target is the full [DSL contract](../Documentation/DSLDesign.md) and all 78
TLC-marked upstream families at `tlaplus/Examples` revision
`ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10`. The 234 published
module/configuration pairs are a baseline, not a cap on source-defined variants.
The [coverage ledger](UpstreamExamples/coverage.json) owns per-criterion, module,
configuration, and evidence status; this checklist owns only the sequence and
admission gates. All evidence the ledger records is historical: it was
recorded at earlier revisions and toolchains and does not apply to the current
head until re-verified there (see the ledger's `evidenceStatus`). The [archived ledger](https://github.com/RoyalPineapple/SwiftTLA/blob/cf35552653ef481a0ca4a7ba35ec117d86b27845/Verification/UpstreamExamples/coverage.json) retains the historical run diary and local diagnostics. Do not credit a partial graph, timeout, or unrun configuration.

## Admit a family

- [ ] Choose one incomplete family from the ledger. Inventory every pinned
      module, published configuration, source-defined variant, and selected
      property/deadlock/fairness setting before implementation.
- [ ] Implement only DSL capabilities required by a named case. The product
      owns DSL semantics, generated Swift and TLA+, and native checking;
      validation infrastructure consumes those outputs and may not supply
      transition or property semantics.
- [ ] Complete all applicable family configurations. For exhaustive cases,
      compare complete initial states, full state-labeled/action-labeled
      graphs, selected property and deadlock verdicts, and provenance on both
      paths: generated TLA versus pinned upstream TLC, then generated Swift
      versus generated-TLA TLC. For decisive early results, compare verdicts
      and replayable witnesses without claiming graph equality.
- [ ] Perform a Ponytail review and cleanliness pass: remove obsolete paths,
      duplicate witnesses, compatibility shims, and stale evidence. Freeze one
      SHA and obtain full hosted admission before counting the family done.
      Prefer one complete family per follow-up PR; an unusually large split
      remains visibly partial until its last configuration passes.

## Final audit

- [ ] All 19 DSL criteria have final-source acceptance evidence, all 78
      families have complete module and variant dispositions, and every
      applicable configuration has exact hosted evidence. No missing,
      unsupported, timed-out, or truncated result is credited.
- [ ] One resolved typed model feeds generated native Swift and TLA+ export.
      Native checking uses generated transitions and works without TLC, the
      upstream repository, CI, or the parity harness.
- [ ] Replaced code and documentation are removed or migrated; the final
      pushed SHA passes ordinary CI and full independent validation, and the
      worktree is clean.
