# Handoff: bug hunt and soundness fixes (25 Dec 2026)

Ranked findings: `bughunt/RANKED-BUGS.md` (project files). Harness and triage notes: `bughunt/triage/`, `bughunt/tools/`.

## Open PRs (RoyalPineapple/SwiftTLA)

| PR | Branch @ head | State | Next step |
|---|---|---|---|
| 679 Refuse extensions that replace standard words; require MemberImportVisibility | `claude/shadowing-extensions-1798124175` @ 0c597de74 | Ready. Recheck findings fixed in 704e033c6; main (#704) merged. CI not yet run on this head. | Recheck of 704e033c6, then green CI, then merge. |
| 682 Assumption-only check runs the author's getters | `claude/assumption-author-code-1798124165` @ 8c230b81 | Ready. Recheck PASSED at 8c230b81. Conflicts with newer main. | `git merge origin/main`, resolve, push, merge when green. Needs PR 641 (CarTalk port fix) on main. |
| 676 Overflow test flake + sorted `#oneOf` refusal reasons | `claude/overflow-trap-1798124172` | Handed to "Let #oneOf pick at random". | — |

Merged: 710 (owned call written once; landed inside PR 714, 83bd5c29, on 25 Dec; check that the moveAhead send/request recheck in soundness/review-710/ was addressed there), 629 (`#choose` over maps uses the native order; follow-up: order records and sets of records, 7 example cases still fail `_defined`), 654 (`.pending` that changes nothing is a wait), 697 (its fixtures in CheckFixtures). The hand-written ==/hash gate rule went into PR 704. A later review (`soundness/review-eda29603f/REPORT.md`) found `extension T: Hashable, RawRepresentable` still gives custom identity: open.

## Open, known (no PR)
- Set closure that can trap, order-dependent (`Set(0..<n).contains { x in x == 0 || 10/(x-1) > 0 }`): held or crash by hash seed. Decided fix: on the new checker, evaluate such closures on every member. See RANKED-BUGS.md.
- Checks that still run regenerated Swift: initial states, `@Refinement` mapping, `@In(values)`, fairness `on:`, `@Fair(.each)` domains, non-process step asserts. Table: `bughunt/regenerated-swift-survey.md`.
- `while:`/`without:` condition on eventually-claims: design note `upstream-suite/eventually-only-fairness.md`, TLC runs in `upstream-suite/eventually-tlc/`. Not approved; build after the switch.

## How things were tested
- Each PR: GateTests TLC tests (pinned `tla2tools.jar`; set `FINITE_GRAPH_TOOL_ROOT` to a built `.build/finite-graph-tools`), `scripts/check-exported-tla.sh` with `TLC_JAR`, and filtered `swift test`. Swift 6.4.3 on Linux.

## Traps
- A full test build takes 40-70 min on 4 cores, and each worktree's `.build` is ~11 GB. Keep one `.build`; delete others.
- Drafts run only cheap CI; `swift-tests` fails on a draft by design. Mark ready to run the suites.
- Since #647, a `#check` fixture must live in the gated `Tests/CheckFixtures` target.
- Under MemberImportVisibility (PR 679), a test file using `#check` must `import SwiftTLA` and write `SwiftTLATesting.CheckReport`.
- Don't wait for CI or builds with long `sleep` inside a subagent: each wait re-sends its whole context.
- Commit as `RoyalPineapple <219578+RoyalPineapple@users.noreply.github.com>` (author and committer).
