# SwiftTLA handoff, 25 December 2026, 18:05 UTC

For the owner, or any person or coding agent (Codex, Claude), going on with only the repo and this folder.
Everything here was reported by the people who did the work; nothing was rerun for this page.
There is one note per piece of work in this folder. If a note is newer than this page, believe the note.

## Read this first
- `main` works today. Nothing below has to be finished for it to keep working.
- PR 704 and the small batch 712 are on main. The job that matters now is **the second merge** (queue item 3).
- If you only have an hour, fix the review's blocker B1 on that branch, or land one small PR from the queue.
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

## The queue (25 Dec 18:05 UTC, replaces any other order in these notes)
1. DONE: PR 704 (`b933f9aaa`) and PR 712 (`e6050b10`, with 655, 657, 665, 669, 674, 687, 713).
2. Small PRs:
   - 715 (CI only: LinkedRunTests uses the ordinary job's build). The owner agreed to merge it once the ordinary Linux job is green in manual run
     51822144525, LinkedRunTests ran there (18 tests) and no job is red. The PR's own red check is a leftover from when it was a draft.
   - 710: patched at `f9d530332`. DON'T merge until a test settles whether its early outputs can reorder sends (two reviewers disagree).
   - 714 (identity fix) at `cc2fad83`: waits for a recheck of its last two shapes.
   - 716 (NoStuckMailbox), draft, blocked: TLC reports a false alarm (Q_Quiet). See `stuck-mailbox.md`; the plan is fix A, on the new runtime.
   - Then 667, 679, 682.
3. The second merge: branch `claude/project-thread-o53tkt-merge2` @ `4e99f6697` (shapes, app entry points, main with 712). Push only there.
   - Blocker B1 (HIGH), being fixed: `#check` counts a holder's own turns as busy, so it can say "held" where TLC finds a violation.
     Report: `soundness/review-merge2/BLOCKERS.md`. B2 is reported fixed in `c9a6925df`. Both need a recheck.
   - The seven WL_OC shapes are settled: the saved graphs were outdated and are recorded again.
   - Shapes: 162 of 195 match TLC. That counts the composer in tests, NOT `#check`, which still searches the old machine. The 13 AW shapes
     (a holder that awaits an answer) match in the composer and fail in `#check` with `memberMismatch`.
   - Then a clean shape suite and a full green run. No auto-merge before that.
   - Owned copies are not in it: 24 of 27 match; the 3 PLA shapes lose states (`owned-copies-and-generics.md`).
4. Move `#check` ONCE, straight to the composed Checker on the composer. Don't port today's search (owner, 25 Dec 16:36 UTC). The scope is owed.
5. Delete the old runtime and the old checker.

After every landing, merge main into the combined branch the same day.

## Job 1: PR 704: done
On main as `b933f9aaa`. The author's struct is the state for the app and the checker. Follow-ups are in Job 2.

## Job 2: small pull requests that land by themselves (written 11:00 UTC; the queue above is newer)
Gap (c) below landed with 712.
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

## Job 3: merge 2, the pieces (table from 11:00 UTC; the queue above is newer)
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
- Active again since 25 Dec 16:37 UTC: bring the composed Checker level with today's `#check` (answers, traces, reports, speed).
  Branch `claude/project-thread-if4ssk-speed` @ `652739a96`: the first speed fix is regenerated and not measured yet.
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
