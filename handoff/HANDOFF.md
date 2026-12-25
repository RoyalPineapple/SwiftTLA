# SwiftTLA handoff, 25 December 2026, 09:30 UTC

Written by the coordinator from thread reports. Lines marked (reported) were not rechecked.
Written so that any person or coding agent can go on with only the repo and this folder.
One note per piece of work is in this folder. If a note is newer than this page, believe the note.

## The goal
Three merges to main, in this order. Each needs a full green CI run and a review by someone who didn't write it.
The owner has approved merging each one when both are true; no further approval is needed.
Merge small and often: finished work doesn't wait for unrelated work.
1. **The author's struct is the state.** PR 704, branch `claude/project-thread-hvng2x`.
2. **All 195 composition shapes match TLC, and the old runtime is deleted.** Can land in pieces.
3. **The composed Checker replaces today's checker, and the old one is deleted.**

## Start here: PR 704
- Outside review: PASS with notes at `9029c16d` (`soundness/review-704/REPORT.md`) (reported).
- After that head: `699ad4bd` (Deli macro names), `fe94cf1e` (Deli chapter 4 rewritten),
  `776aa999` (a turn that read a service reply but changed nothing is now taken; recheck asked for). Head is `a06ca1f5`, full CI run 51759708260.
- **HOLD, do not merge yet.** The new chapter 4 gives 18,362 states in Swift and 17,162 in TLC. Same verdicts, same depth 43.
  Cause (reported): Swift's check looks for mailbox room only when a branch really sends. The TLA+ export and the app's runtime
  look first, for the most the action can send. Without that one guard TLC also counts 18,362. Small model: Swift 11, TLC 10.
  Still open: which side is right, whether a wrong "held" is possible, and whether today's main has it too. See deli-chapter-4.md.
  Files: `soundness/deli-ch4-1200/`. The hold ends when the cause is known and an outside reviewer has ruled.
- Then: a full green CI run on the final head. Recheck any later commit that changes runtime or check behaviour.

## Merge 2
- Shapes branch: `claude/project-thread-o53tkt-shapes`, head `66c82c9e`: 157 of 195 match, 154 also on names (reported).
- Left: 33 owned-copy shapes (merge b48e24f, see owned-copies-and-generics.md: the library builds; the earlier macro failures came from an old package file in one local setup, not from the merge; shape tests are being rebuilt, none run against TLC yet) and 5 that differ because the TLA+ export was wrong
  (idle guard `9af3d449`, "Run linked models on one shared protocol").
- App entry points: `claude/actor-picks`, head `493a4f296`, not built (reported). The crash fix (a refused send after silent turns recurses) is on
  `claude/project-thread-2ogf8s-entry-wip` at `aafd8012`, untested.
- PR 689 is blocked: an `assert` in an extension can hide a model's own `assert`. Fix `9b039a94` waits for a recheck.
- Receive-step room guard: `claude/project-thread-6vefh7-receive-guard`, `2a9cdfa8b`, waiting for review.
- Deleting the old runtime removes about 8,450 hand-written and 6,900 generated lines (measured).
- Old tests move to the struct in PR 709.

## Merge 3
- Composed Checker: PR 672, `claude/composed-checker`. 360 real scenarios beside today's checker, no wrong answer found.
- Missing: refinement claims (PR 696), random runs, speed (4.75 billion instructions against 2.37 billion on ComposedGrid,
  measured before the latest fixes), and four slow ports that wait for the reachability fix.
- PR 710: TLC finishes the whole Checker on every 1- and 2-state graph, 95,292 states, the same as Swift. Waiting for review.
  It lands on its own once 704 is in.

## The composed runtime (high priority, runs beside the merges)
- `Driver<Model>`: an owned model, its mailbox and a scheduler. Branch `claude/project-thread-zkwr8r-driver`, `431a3a9e4`.
- Written out by hand it gives 12 states in SwiftTLA and in TLC (reported). Next: the macro generates it, which first needs
  owned holders emitted straight from the struct, without `_OwnedHolding`. See composed-runtime.md and services.md.

## Rules that must survive the handoff
- The project's ten principles, and: anything that compiles should work.
- Never say "proven". Say "checked on every graph up to N states" or "matches TLC on this list".
- A refusal after a write is a compile error. Rewrite the model; don't exempt it, and never bring back undo.
- The author's struct is the state. No second state type.
- No slow path in the end: the old machine is deleted, not kept as a fallback.
- Each landing deletes what it replaces.
- Builders don't review their own work.
- Don't run jobs on the owner's Mac until the owner says so. Use CI or Linux.
- Never put a work email address in anything public. Commit as 219578+RoyalPineapple@users.noreply.github.com.

## The compiler: the bar (owner, 25 Dec 10:52 UTC)

The compiler stays ordinary Swift for now; only the runtime and the checker become models. The owner's bar for it: "good idiomatic clean clear well documented swift that would be instantly recognizable to anyone whos built a compiler before".

- Every change to the compiler meets this bar from now on.
- Order for the cleanup: first delete the macro's older reader and the paths only gate-refused models use, so the gate is the one reader. Then name the passes in the usual order (parse, resolve names, check types, lower, emit), document each one, and have a fresh reader explain it back from the source alone.
