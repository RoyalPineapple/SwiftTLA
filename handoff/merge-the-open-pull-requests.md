# Merge queue, CI queue and the shapes branch (25 Dec 2026, 11:10 UTC; status 18:10 UTC)

## Status at 18:10 UTC
- PR 704 landed (main b933f9aa), PR 712 landed (main e6050b10). The queue is at the top of open-prs.md.
- Lessons from today's two red 712 runs: (1) a batch of PRs from main can clash with a big merge in ways no single
  PR shows: 704's `caseBinding` took `[String]`, 674 made output labels `[String?]`. (2) A batch merge can half-merge a
  file: 687's `enum Jug` state with main's String-keyed helpers in DieHardestParallel. Before blaming a PR, build the
  gate at the head without it.
- Merging a squash of a branch you already hold: if main's tree equals a head the branch has, `git merge -s ours`
  records ancestry with no change (done on merge2 for 704).
- Engines when one side deleted runtime API the committed engines still call: add a temporary shim file with the old
  names, run scripts/generate-engine-machines.sh, delete the shim, run it with --check.
- Push first, check locally in parallel (the owner's rule since 13:01 UTC).

Owner until now: the "merge the open pull requests" work. It drove the order of merges to main, the Linux CI queue
and the shapes integration branch. Lines marked (reported) came from other work and were not rechecked here.

## Merge rules
- Squash merge only: `gh api -X PUT repos/RoyalPineapple/SwiftTLA/pulls/N/merge -f merge_method=squash -f sha=<40-char head>`.
  A green PR that shows "blocked" still merges this way. Never bypass a required check or review.
- Required checks on main: `swift-tests` (aggregate), `apple-platform-examples`, `canonical-corpus-export`.
- A PR that changes what a check claims, or what the runtime may do compared with the check, needs an outside
  review (someone who didn't write it tries to break it) that passes at its head, or at its head plus main merges only.
  Cleanup and speed-only PRs are exempt.
- A PR must delete what it replaces, or say in one line of its description why it only adds.
- Never merge 586. 620 and 630 are prototypes and stay unmerged.
- Don't force-push, don't close and reopen a PR to start CI, don't delete branches.

## How to run the full CI by hand
Draft PRs run only the cheap checks. For the full run on a branch's current head:
`gh api -X POST repos/RoyalPineapple/SwiftTLA/actions/workflows/ci.yml/dispatches -f ref=<branch>`,
then `gh api "repos/RoyalPineapple/SwiftTLA/actions/workflows/ci.yml/runs?event=workflow_dispatch&per_page=1"`
gives the run id. Run one at a time; runners are scarce, and main goes first.
Job logs: `gh api repos/RoyalPineapple/SwiftTLA/actions/jobs/<job id>/logs`.

## PR 704, merge 1 (branch `claude/project-thread-hvng2x`)
- Ready for review (not a draft), so every push starts the full CI on the pull request.
- Head at 11:05 UTC: `bd765b72`. On it: the pollAsksAgain fix (`776aa999`), test clients importing `@_spi(Checking)`,
  Deli chapter 4 rewritten, the refused-`send` fix (`d0887cd0`, a refused send ran inside steps then took the input),
  and the room-first checker fix (`bd765b72`: before a step runs, the Swift checker waits for room for the most the step
  can send, as the export and the app do; Deli chapter 4 now matches TLC at 17,162 states).
- Still to come before merging: the outside-client test fix (WiredSystemTests, PrimitiveTypeOwnershipTests,
  ProcessClientBoundaryTests build client packages that now need the SwiftTLAGate plugin).
- Scope is closed: anything else found goes in its own PR after 704, unless 704 itself causes a wrong answer main
  doesn't give.
- Outside review: PASS with notes at `9029c16` (`soundness/review-704/REPORT.md`), services PASS (`SERVICES.md`),
  linked copies PASS with notes (`LINKED-COPIES.md`). A recheck of everything since `9029c16` is running. Open
  question for it: can a circular room wait give a wrong "held" through `#check` on 704 where main is right, or does
  the app halt on 704 where main waits? If yes, it blocks 704.
- Merge when all three hold: the recheck passes the final head, the outside-client fix is in, and CI is green on it.

Final steps, exact commands:
```
H=$(gh api repos/RoyalPineapple/SwiftTLA/pulls/704 --jq .head.sha)
# every check run on the head must be success or skipped (none failed, none pending)
gh api "repos/RoyalPineapple/SwiftTLA/commits/$H/check-runs?per_page=100" \
  --jq '.check_runs[] | "\(.conclusion // .status) \(.name)"' | sort | uniq -c
# the three required checks must say success
gh api "repos/RoyalPineapple/SwiftTLA/commits/$H/check-runs?per_page=100" \
  --jq '.check_runs[] | select(.name=="swift-tests" or .name=="apple-platform-examples" or .name=="canonical-corpus-export") | "\(.conclusion) \(.name)"'
# merge (squash), pinned to the head you checked
gh api -X PUT repos/RoyalPineapple/SwiftTLA/pulls/704/merge -f merge_method=squash -f sha=$H
```
After it lands: tell the owners of PR 712, 710, 688, 682, 679, 667, the app entry points and #oneOf to merge main.

## Merge 2: smaller PRs, in this order, each after 704 is on main
1. App entry points (`claude/actor-picks`) and #oneOf, in parallel. Each needs a main merge and a green full run.
   - actor-picks at `b2318890` (run 51748469584) failed: AccessoryResetPair (take `9029c16d`, and `699ad4bd` for the
     Deli macro), ServiceCallTests:44 (fixed at `0f6e9672`), Deli ch4. A fix for a recursion after a refused send is
     pending. Review is queued with the break-test reviewer right after 704.
   - #oneOf: current line is branch `claude/project-thread-o53tkt-oneof-wip` at `75a7557a` (work in progress,
     not yet compiled; it adds a recheck fix on top of `b46dc3aa`), not PR 598. H1 is rechecked as fixed; the H2
     fix (`1c5c4a68`) and `75a7557a` still need their recheck. Close 598 once #oneOf lands.
2. Shapes (`claude/project-thread-o53tkt-shapes`, head `66c82c9e`, 157 of 195 match, 154 also on labels, nothing
   lost). Needs a main merge and an outside review of the composer changes. It may land before 195 if every shape that
   doesn't match is a known gap that fails loudly when it starts to match, and the description gives the count.
3. Delete the old runtime only when the gap list is empty: about 8,450 hand-written and 6,900 generated lines
   (measured on `8780191d`), and 3,621 test lines; 50 test files need edits.

## Shapes branch: how to take a piece
- `git merge` the piece, then `scripts/generate-engine-machines.sh` (about 5 minutes; never hand-resolve files in
  `Sources/SwiftTLA/Engine`). Build `swift build --target SwiftTLAMacros` to check that it compiles. A pre-commit
  SwiftLint hook refuses lines over 150 characters.
- Never lose a shape that already matched. Counts come from a full `ComposedShapeTests` run on Linux.
- Heads in order: c0cdecc7, 07d15941 (138), c7507235, 867eee4f, a8716617 (139/127), d1a7d233, c605aeba,
  2c9b2642, 8780191d (154/151), 7372acea, aae80e40 (157/154), 2ff6df6c, 66c82c9e.
- The owned-copies merge (`57296afc` onto `66c82c9e`) is `b48e24f0` on the work-in-progress branch
  `claude/project-thread-o53tkt-owned-copies-wip` (now `96b50775`), NOT on the shapes branch: 7 owned-copy shapes
  still differ from TLC (see owned-copies-and-generics.md). Take it onto the shapes branch only when it builds and
  loses no shape.
- Waiting to come in: `ed62d91f`
  (owned-copy refusal test fix), the idle guard `9af3d449`. Held on purpose: `66cd1e467` (room circle: flags an inbox
  that is only full for a moment; waiting on one rule for every kind of link), `51a8be4`, `63d24136`.

## Other open PRs
See open-prs.md (16 open at 11:00 UTC; the list below is older).

### Older list (09:00 UTC)
- 688 `56d1d1df` (ready): red and conflicting; needs review.
- 682 `8c230b81` (ready): its review pass holds; it was conflicting, and a main merge was in progress.
- 679 `311ade4e` (ready): blocked on its soundness review; conflicting.
- 710 `6c5d2594`: after 704, on review.
- 694, 687, 674, 669, 668, 667, 665, 662, 657, 655, 625, 607: drafts; each must merge main, go green and, where it
  changes a claim, pass a review. Many will conflict after 704.
- 598: superseded by #oneOf `b46dc3aa`. 586: never merge. 620: prototype.
- PRs into other branches (not the main queue): 709 and 699 (shapes / older trial), 701, 693, 690, 689 (hvng2x),
  696, 686 (composed-checker), 673, 672 (shared line).
