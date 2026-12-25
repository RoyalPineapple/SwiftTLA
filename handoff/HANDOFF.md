# SwiftTLA handoff, 25 December 2026, 11:00 UTC

For the owner, or any person or coding agent (Codex, Claude), going on with only the repo and this folder.
Everything here was reported by the people who did the work; nothing was rerun for this page.
There is one note per piece of work in this folder. If a note is newer than this page, believe the note.

## Read this first
- `main` works today. Nothing below has to be finished for it to keep working.
- There is one job that matters: **get PR 704 into main.** Everything else waits for it or can wait.
- If you only have an hour, do the 704 checklist and stop.
- Nothing lives only in someone's head or container: if it isn't on a pushed branch or in this folder, treat it as lost and don't look for it.

## Words used here
- **Gate:** the build step that reads a model and refuses what SwiftTLA can't represent. It writes the record that `#check` and the macro rely on.
- **TLC:** the standard TLA+ checker. We export each model to TLA+ and compare. **Held:** the check's word for "this claim is true in every state".
- **Members:** models inside a model. `@Owned` is held and run by its holder. `@Linked` runs on its own and gets messages through a mailbox. **Copies:** a dictionary of members.
- **Turn:** one step of a model's own process. **Shapes:** 195 small test models covering the ways to combine members; each is compared with TLC.
- **Composer:** the new code that checks a model with members straight from its struct (`LinkedComposition`). The **old machine** is what it replaces.
- **Outside review:** a person or a fresh agent who didn't write the change tries to break it: small models where the app, `#check` and TLC could disagree. If you wrote the fix, start a new agent session with only the diff and the soundness cases, and ask it to find a wrong "held".

## The goal: three merges to main, in this order
Each needs a full green CI run on its final head, and a review by someone who didn't write it.
The owner has approved merging each one when both are true. Merge small; finished work doesn't wait for unrelated work.
1. **The author's struct is the state.** PR 704.
2. **All 195 composition shapes match TLC, and the old runtime is deleted.** Can land in pieces.
3. **The composed Checker replaces today's checker, and the old one is deleted.**

## The queue (25 Dec 12:10 UTC, replaces any other order in these notes)
1. PR 704. The owner armed auto-merge. Nobody pushes to its branch.
2. One batch of small reviewed fixes in one CI run: 710, 712, the identity fix, the `_mostSends` fix.
3. The second merge as ONE pull request from ONE combined branch: the shapes (`756032d8d`) plus the app entry points (`claude/actor-picks`), and owned copies if ready.
   They conflict in about 12 files of the core runtime and composer. First 704's head goes into actor-picks, then that goes into the shapes.
   Keep each piece a separate merge commit, so it can be taken out. If the combination is slow, the shapes land alone.
4. Delete the old runtime.

After every landing, merge main into the combined branch the same day.

## Job 1: PR 704, branch `claude/project-thread-hvng2x`, head `0deb6be5`
All the code is in. Every push starts a new full CI run; this head should be fully green.

Checklist:
1. **Room before a step.** The Swift checker must wait for mailbox room for the MOST a step can send, before the step runs.
   Ruled on 25 Dec: the app and the TLA+ export already do this, and the checker was wrong (main has the same hole).
   **Pushed in `bd765b72`:** chapter 4 gives 17,162 states, the same as TLC. Its recheck is asked for.
   Done: Desk/Bell gives the same 10 states and 9 edges as TLC; the case with `press` weakly fair gives no wrong "held", before or after the fix.
   Left: the rerun of the shapes that link members, which runs inside CI on the new head. See `deli-chapter-4.md`.
2. **Outside-client tests: done, in `9a7c94af`** (25 pass). The gate refuses those models on main too, so 704 breaks nothing there.
   Per test: file, line, error and fix are in `shapes-and-704-ci.md`.
3. **Review of the final head: passed with notes at `9a7c94af`.** Only regenerated engine files (`ClaimReview.swift`, `FairGroupSearch.swift`) come after it.
   Run `scripts/generate-engine-machines.sh` before pushing any merge to this branch.
   A second review found a wrong "held" for value types with their own equality. Main has it too (run on `98798ab4`), so it does not hold 704. See Job 2.
4. All green and reviewed: merge. No further approval is needed.

If you can't settle a question in this checklist, don't merge. Leave 704 open, and write down what you found. `main` is fine without it.
Where an older note disagrees with this page on a head or a status, this page is newer.
704 is no longer a draft, so every push runs full CI. The old "CI on drafts is cheap" advice is out of date.

The scope is closed. Anything else found goes in its own PR, unless it's a wrong answer that 704 causes and main doesn't have.
If step 1 or 2 drags on, don't widen 704: say so to the owner.

## Job 2: small pull requests that land by themselves, after 704
- **First: wrong "held" answers that are on main today.** The room fix in 704 does not close them. One small PR for three gaps:
  (a) `#check` says held where TLC finds `NoUnacceptedMessage` violated (cases G_Once, G_PingT);
  (b) there is no `NoStuckMailbox` claim, so full mailboxes waiting on each other in a circle pass the check and hang the app;
  (c) new with 704, not on main before it: `_mostSends` counts too few for `self.$m.send` and for an action that shares a helper's name.
  Cases: `soundness/room-circle` and `break-tests.md`. Each fix needs a test that fails without it.
- **Second: another wrong "held" that is on main today.** An extension that gives a value type its own equality (`Hashable`, `RawRepresentable`), or an enum
  with a payload, makes `#check` merge different values and stop after 1 state. Fix: branch `claude/project-thread-hbx1gz-identity-ext`;
  report: `soundness/review-eda29603f/REPORT.md`.
- 710 (review passed), then 679 and 682, each when reviewed and green. `open-prs.md` says what every open PR is and what it waits for
  (sorted on 25 Dec).
- N1: a false `assert` in an action of a process model crashes the check. The cause is in `shapes-and-704-ci.md`.
- Gaps to fix in the gate: a plain `async` method on a model, and a model's own enum named `Int`.
- Nine linked-copy shapes crash the composer instead of being refused (`break-tests.md`).

## Job 3: merge 2, in this order
| Piece | Branch | State | Note |
|---|---|---|---|
| Shapes | `claude/project-thread-o53tkt-shapes` @ `332369d23` | 157 of 195 match, 154 on names too (counted at `66c82c9e`); recount needed | `shapes-and-704-ci.md` |
| Idle guard in the export | `claude/links-generated-candidate-idle-shapes` @ `52febd4f` | builds, probe test passes with TLC; graphs NOT re-recorded: CompositionShapeTLCTests fails on the shapes branch itself (`7372acea`, `Tests/CompositionShapeTests/Refused` is gone), fix that first; 38 other shape failures not compared with the base | `linked-models.md` |
| Owned copies (33 shapes) | `96b5077`, bundle in `copies-hold-members/` | 20 of 27 match; 4 wait for the idle guard, 3 lost states in the merge (a copy's process awaiting an answer) | `owned-copies-and-generics.md` |
| App entry points | `claude/actor-picks` @ `fe0383b4` | every target builds; no tests run yet, a full CI run is next | `app-entry-points.md` |
| Delete the slow step | `claude/held-step-delete-wip` @ `66ef4ed4e` | library, demos, engine and service models build; refused test models are being deleted (the owner agreed) | `held-step-and-oneof.md` |
| Room guard for receive steps | `claude/project-thread-6vefh7-receive-guard` @ `2a9cdfa8b` | waits for review | `soundness-reviews.md` |
| Tests off the old machine | `claude/project-thread-n0v5t2-struct-extras` | pushed, build not finished; 59 files to move | `deletions-and-tests.md` |

Before app entry points land: the gate must refuse ANY declaration named `assert`, at any scope, with backticks removed.
Fix `9b039a94` is blocked in review, because six spellings still hide the model's own `assert` (`soundness/review-9b039a94/REPORT.md`).

Then delete the old runtime: about 8,450 hand-written and 6,900 generated lines (measured).

## Job 4: the composed runtime (high priority for the owner)
Concurrency and actors should be a primary reason to use SwiftTLA, so messages may arrive at any time.
- `Driver<Model>` is an owned model, its mailbox and a scheduler. The macro now generates it, and its graph equals TLC's (12 states, 15 steps).
- Branch `claude/project-thread-zkwr8r-driver-picks` @ `b3ed1d9c8`; gate suite 596 of 596. Waits for review with the scheduler reply,
  `claude/service-reply-from-argument` @ `e176a5d2`.
- Next: the scheduler reply in the Driver, then every owned holder emitted straight from the struct. See `composed-runtime.md` and `services.md`.

## Job 5: merge 3
- Composed Checker: PR 672, then 696 (refinement), then 711 (speed). No scenario where it disagrees with today's checker: 73 match,
  22 decide more, 4 undecided.
- Speed: 4.22 billion instructions against 2.35 billion today. The causes are measured: a whole Checker copied at every input (23%),
  turns copied (17%), one dictionary lookup (6%). See `temporal-claims-and-speed.md` and `composed-checker.md`.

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
