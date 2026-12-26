# SwiftTLA handoff, 26 December 2026, 11:50 UTC

This page is for the owner, or for any person or coding agent (Codex, Claude) who carries on with only the repo and this folder.
Every PR state, branch head and CI result on this page was read from GitHub on 26 Dec (jobs 1 and 4 at 11:45 UTC, the rest at 10:00 UTC).
State and shape counts come from the notes of the people who measured them, and each count says what it measures.
This folder has one note for each piece of work. If a note is newer than this page, believe the note.

## Read this first
- `main` (`83bd5c290`) works today. It keeps working even if nothing below gets finished.
- **Codex owns the work in flight from 26 Dec ~11:40 UTC.** The Claude threads have pushed and stopped. Order: PR 717
  first (job 1), then the composed Checker branch, which carries PR 718's fairness work (job 4). The one-member design
  (`brief-one-member-design.md`, `answers-to-codex.md` sections 17 and 18) waits for its review before anyone builds it.
- Everything lives on a pushed branch or in this folder. If it isn't in one of those places, treat it as lost.
- Evidence (soundness reviews, bug hunt, cleanup, engine-composition, composition graphs, split-check, spikes) is in the
  private repo RoyalPineapple/SwiftTLA-support, same paths as the project files; start with its README.md. Its copy of
  `handoff/` is a snapshot from 26 Dec ~10:20 UTC: this branch is the current one.
- **Each branch has one owner at a time.** Before you push to a branch, check its owner in the job list below. If you
  take a branch over, write your name in its note first.

## 1. What we've been working on
SwiftTLA lets you write a state machine as an ordinary Swift struct, check it, and ship the same code. For the last
week the work has had one goal: **one runtime and one checker, both built from SwiftTLA models**, with the old
hand-written ones deleted. The owner split it into three merges to main:
1. **The author's struct is the state** (no second generated state type). DONE: PR 704, `b933f9aaa`, 25 Dec.
2. **Every composition shape on one runtime**, plus app entry points and `#oneOf` at run time. In flight: PR 717.
3. **The composed Checker replaces today's checker**, and the old checker and old runtime are deleted. In flight.

Also landed on main on 25 Dec:
- PR 712 (`e6050b10`): PRs 655, 657, 665, 669, 674, 687 and 713 in one batch.
- PR 715 (`713c5da2`): LinkedRunTests runs from the ordinary job's build.
- PR 714 (`83bd5c29`): the gate refuses identities that come from an extension. It also carries PR 710, which writes
  an owned call into its holder's step only once. 710 is closed as included.

## 2. What's in flight
- **PR 717**, the second merge, at `32d414326`. The soundness review passed up to `0ea57671d`. The red shape tests at
  `0ea57671d` are handled: 15 owned-copy shapes the composer can't read are listed as gaps, and six PNA/POA owned-copy
  shapes stay refused by `#check`. Five failures in the main test suite at `0ea57671d` come first (job 1, step 0; one is a soundness question).
  Then the new refusal needs an outside review, a green PR run and a green TLC run. Auto-merge is
  OFF; merge by hand. Details: `merge2-fixes.md`.
- **The composed Checker** (merge 3): draft PR 672 on `claude/composed-checker`, head `838c700f7`. That head includes
  the fairness marks (PR 718, merged into it). Work is moving it off its scaffolding (`MachineSide`) and onto the
  author's structs (`CompositionSide`).
- **The composed runtime**: `Driver<Model>`, built from a model, its mailbox and a scheduler. It is on
  `claude/project-thread-zkwr8r-driver-reply` @ `e09d20d0b` and has no PR yet.

## 3. Where we're going
The finish line: the logic of SwiftTLA's runtime and checker is written in SwiftTLA. SwiftTLA and TLC check it on every
small input, and it runs as fast as the same code written by hand. This is NOT true yet, so don't claim it.
The first user is SwiftTLA itself: if we can build SwiftTLA in SwiftTLA, it's good enough for anyone.
Concurrency and actors should be a main reason to use the product. So the checks must cover what real actors do:
messages that arrive mid-work, full mailboxes, and any delivery order.

## Words used here
- **Gate:** the build step that reads a model and refuses what SwiftTLA can't represent. It writes the record that
  `#check` and the macro rely on.
- **TLC:** the standard TLA+ checker. We export each model to TLA+ and compare the results.
- **Held:** the check's word for "this claim is true in every state". A **wrong "held"** is the worst bug we can have.
- **Members:** models inside a model. An `@Owned` member is held and run by its holder. A `@Linked` member runs on its
  own and gets messages through a mailbox. **Copies:** a dictionary of members.
- **Turn:** one step of a model's own process.
- **Shapes:** 195 small test models that cover the ways to combine members. Each one is compared with TLC.
- **Composer:** the new code that checks a model with members straight from its struct (`LinkedComposition`). It
  replaces the **old machine** (`SystemMachine`).
- **Outside review:** someone who didn't write the change tries to break it. They use small models where the app,
  `#check` and TLC could disagree. If you wrote the fix, start a fresh agent with only the diff and the cases in
  `soundness/`, and ask it to find a wrong "held". Results go in `soundness-reviews.md`.

## The jobs, in order
| # | Job | Branch @ head | PR | State (26 Dec 10:00 UTC) | Next step | Note |
|---|---|---|---|---|---|---|
| 1 | Land the second merge (owner: Codex) | `claude/project-thread-o53tkt-merge2` @ `32d414326` | 717 (ready, auto-merge OFF) | Review passed up to `0ea57671d`. `e15ab62b6` lists 15 owned-copy shapes the composer can't read; `32d414326` keeps #check refusing owned copies that await a supplied link (WL_OC_PNA was 59 states vs TLC 58). New PR run started by that push; no TLC run yet | 0. FIRST: five failures in SwiftTLATests at `0ea57671d` (ordinary job and TLC run), probably from the room reservation now applying to own steps and deliveries: SystemFollowsSchedulingModelTests:105, **CheckingMachinesTogetherTests:75 (`recallArrives` now violated: a SOUNDNESS QUESTION, compare with TLC before touching the test)**, LiveMachineTests:91 (refusal text only), LinkedRunTests:42/:84 (120 s timeouts), SystemSchedulingModelTests:463 (TLC timeout). 1. Run the shape suite on `32d414326`. 2. Outside review of the `32d414326` refusal. 3. Start the TLC run (`ci.yml` dispatch). 4. Merge by hand when the PR run and the TLC run are both green | `merge2-fixes.md` |
| 2 | 717's follow-ups | new small PRs off main after 717 lands | none yet | Measured, not built | (a) The composer refuses OS_Desk and OS_Hall by name, or handles them: today it finds 1 state and 0 edges where TLC finds the whole graph. (b) Room check for an owned member's own turn (QHost: `#check` 5 states, TLC 4; main has this bug too). (c) Delete the stand-in send counts by moving the KnownGateGaps holders into a target that runs the gate plugin. (d) When a `@Linked` holder has a `@Process`, the refusal names the wrong cause | `merge2-fixes.md` |
| 3 | Owned copies that hold members | `claude/project-thread-o53tkt-owned-copies-wip` @ `96b507751` | none | 24 of 27 owned-copy shapes are right: 20 equal TLC, and 4 have TLC graphs recorded before the export's idle guard. T_OC_PLA and WO_OC_PLA lose states (110 of TLC's 169) | First merge in 717's branch (or main, once 717 lands). Then find where T_OC_PLA loses states | `owned-copies-and-generics.md` |
| 4 | Move `#check` once, straight to the composed Checker (owner: Codex, after job 1) | `claude/composed-checker` @ `838c700f7` (verified). Unfinished: `2688feb3d` on `claude/project-thread-if4ssk-fairness`, a single-model opener for the struct-side comparison, NOT compiled or run; verify, then merge or drop (`composed-checker.md`). **Codex works on `claude/composed-checker`** | 672 (draft, open). Its base is the shared line `claude/links-generated-1798115914`, NOT main: no open PR takes the composed Checker to main yet. Retarget 672 to main (or open a new PR) after 717 lands. PR 718 (fairness) is closed and was merged into `claude/composed-checker`; its branch is spent apart from `2688feb3d` | Compared side by side with today's checker: no case where it is wrong. Speed on ComposedGrid: 2.86e9 instructions against today's 2.35e9 | Work through the items listed in `composed-checker.md`, in order; the first is OS_Desk/OS_Hall after 717. Fairness on the struct side is done (30 shapes decide and hold, as today's `#check` and TLC do). PRs 696, 711 and 718 are merged into this branch, so their branches are spent. Then switch `#check` over and get an outside review. Today's checker is NEVER ported to the new runtime | `composed-checker.md`, `temporal-claims-and-speed.md` |
| 5 | Delete the old runtime and the old checker | after jobs 1 and 4 | none | About 8,450 hand-written and 6,900 generated lines (measured 25 Dec) | Delete them in the same PR that moves their last user | `deletions-and-tests.md` |
| 6 | Build the stuck-mailbox check again on the new runtime | `claude/project-thread-oqmc3n` @ `b2aaddf80` | 716 (draft, red, review BLOCK) | The design is done. The review blocked it because `#check` reserves room from static counts while the app sends actual counts | After 717 lands, rebuild it on main with "fix A": `#check` and the app both reserve the gate's static count for each step | `stuck-mailbox.md` |
| 7 | The composed runtime | `claude/project-thread-zkwr8r-driver-reply` @ `e09d20d0b` | none | `Driver<Model>`'s graph equals TLC's (12 states, 15 steps) | Put the scheduler reply into the Driver (`claude/service-reply-from-argument` @ e176a5d2, in review). Then emit every owned holder straight from the struct | `composed-runtime.md`, `services.md` |

Shape count: **162 of 195 shapes match TLC on the composer**, measured at 717's head `0ea57671d` (recounted 26 Dec).
This counts the composer in tests, NOT `#check`. The 15 owned-copy shapes the composer can't read were never part of it.

`open-prs.md` lists the other open PRs and what each one waits for.

## Rules that must survive the handoff
- Follow the project's ten principles. Anything that compiles should work.
- **Each branch has one owner at a time.** Check the job list before you push. Write your name in the note when you
  take a branch over.
- Never say "proven". Say "checked on every graph up to N states" or "matches TLC on this list".
- Some changes alter what a check claims, or what the runtime may do compared with the check. Such a change merges
  only after an outside review at its final head and a full green CI run. Builders don't review their own work.
- A refusal after a write is a compile error. Rewrite the model instead of exempting it, and never bring back undo.
- The author's struct is the state. There is no second state type.
- No slow path in the end: the old machine is deleted, not kept as a fallback.
- Each landing deletes what it replaces. If it only adds, its description says why in one line.
- CI: a push to a ready PR cancels its running CI, and a draft runs only the cheap checks. Run one full run at a time,
  on the PR at the head of the queue. Never force-push, and never close and reopen a PR to start CI.
- Don't run jobs on the owner's Mac until the owner says so. Use CI or Linux.
- Never put a work email address in anything public. Commit as 219578+RoyalPineapple@users.noreply.github.com.

## The compiler: the bar (owner, 25 Dec)
The compiler stays ordinary Swift for now; only the runtime and the checker become models. The owner's bar for it:
"good idiomatic clean clear well documented swift that would be instantly recognizable to anyone whos built a
compiler before".
- Every change to the compiler meets this bar from now on.
- The cleanup goes in this order. First delete the macro's older reader, and the paths that only gate-refused models
  use, so the gate is the one reader. Then name the passes in the usual order (parse, resolve names, check types,
  lower, emit) and document each one. Last, have a fresh reader explain the compiler back from the source alone.
