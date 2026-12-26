# Open pull requests (read from GitHub, 26 Dec 2026, 10:00 UTC)

main is `83bd5c290` (PR 714). 13 PRs are open. The order of work is in `HANDOFF.md`; this page says what each open PR
is and what it waits for. "Required checks" means swift-tests, apple-platform-examples and canonical-corpus-export.

| PR | Branch @ head | Base | Draft | What it does | Required checks at head | Waits for |
|---|---|---|---|---|---|---|
| 717 | `claude/project-thread-o53tkt-merge2` @ `0ea57671d` | main | no | The second merge: every shape on one runtime, app entry points, `#oneOf` at run time | Red: ordinary-testing fails on owned-copy shapes (ComposedShapeTests). Ordinary and the TLC run (51924241999) still running | Fix, one green PR run plus one green TLC run, then a hand merge. Review passed at this head |
| 672 | `claude/composed-checker` @ `838c700f7` | `claude/links-generated-1798115914` | yes | The composed Checker (merge 3). Now includes fairness marks (PR 718) | Not run (base isn't main) | Job 4 in `HANDOFF.md`; retarget to main after 717 |
| 686 | `claude/composed-spill` @ `3da441630` | `claude/composed-checker` | yes | Spill the composed Checker's states to disk past a memory ceiling | Not run | Review; then take it into 672 |
| 716 | `claude/project-thread-oqmc3n` @ `b2aaddf80` | main | yes | NoStuckMailbox claim | Red | Review BLOCK. Rebuild on the new runtime with fix A after 717 (`stuck-mailbox.md`) |
| 690 | `claude/project-thread-a8vmva` @ `8249d6b25` | main | yes | Generic models: `Mailbox<Message>`, `Driver<Model>` | Not run | Merge main in, then an outside review |
| 701 | `claude/project-thread-hbx1gz-copy-proof` @ `13f0dc618` | main | yes | Accept a copy's absence only from the send's own block | Not run | Review; check whether 717 already has it |
| 694 | `claude/project-thread-n0v5t2-digests` @ `eb4b18e7c` | main | yes | Hold the shapes to digests of TLC's graphs (deletes 3,448 fixture lines) | Red (stale) | 717 on main, then rebase onto it |
| 625 | `claude/project-thread-6vefh7-gate` @ `412527e78` | main | yes | Gate reads copies that hold members | Red (stale) | Close as included once 717 lands, after checking that nothing in it is missing from main |
| 688 | `claude/project-thread-0ckteh` @ `56d1d1df3` | main | no | Close wrong passes the engine-model reading found | Red (stale, last push 25 Dec 01:39) | Merge main in, review, CI |
| 682 | `claude/assumption-author-code-1798124165` @ `8c230b817` | main | no | Check an assumption-only model by running the author's getters | Red (stale) | Merge main in; its review pass holds; CI |
| 679 | `claude/shadowing-extensions-1798124175` @ `0c597de74` | main | no | Gate refuses extensions that can replace a standard word; MemberImportVisibility | Red (stale) | Merge main in, recheck of 704e033c6, CI |
| 667 | `claude/project-thread-hbx1gz-refusals` @ `938f69f0a` | main | yes | Say what to write instead when the gate refuses a statement | Red (stale) | Merge main in, CI |
| 662 | `claude/project-thread-grtg5k-kinds` @ `8a75c819c` | main | no | Upstream-comparison mappings (function values, set variants, printed tuples) | Red (stale) | Merge main in, a TLC validation run on its listed cases, then soundness review (it changes what counts as a match) |

"Stale" means the run is from before 704 and 712 landed. On those PRs, merge main in once before you read their CI.

## How to land a PR
- Merge: `gh api -X PUT repos/RoyalPineapple/SwiftTLA/pulls/N/merge -f merge_method=squash -f sha=<head>`. A PR that
  shows "blocked" with green required checks merges this way.
- Auto-merge: `gh api -X PUT repos/RoyalPineapple/SwiftTLA/pulls/N/ccr/auto_merge -f merge_method=squash`. A push
  turns it off; arm it again after a push. Don't arm it on 717 (the TLC run isn't a required check).
- Start CI by hand: `gh api -X POST repos/RoyalPineapple/SwiftTLA/actions/workflows/ci.yml/dispatches -f ref=<branch>`.
  This is the only way to get the TLC-backed suite on a PR head. Never dispatch twice on one branch: the second
  cancels the first.
- A PR marked ready at the same moment as a push can still run as a draft and skip the tests. If that happens, push
  again or dispatch.

## Closed on 25 Dec (branches kept)
710 (in 714), 713 (in 712), 655, 657, 665, 669, 674, 687 (in 712), 699, 693, 689, 673, 598, 586, 607, 620, 668.

## Runs cancelled to free runners (restart at each branch's current head when the queue is empty)
- `claude/project-thread-grtg5k-kinds`: CI and the validation pipeline (PR 662).
- `claude/shadowing-extensions-1798124175`: CI (PR 679).
