# PR 704: the shared line (claude/project-thread-hvng2x) into main

## Final verdict at `9029c16dc366ad2eec774595e40ea20d8e8cc709`: PASS with notes

The app never reached a state outside the check, at any entry point I tried. Nothing overflows. One check path traps
instead of reporting a false assert (N1). That is a crash, not a pass that claims too much.

### What changed in `197b9838..9029c16`

- Five commits are not merges.
- `fa81fb7be` (gate, `ClosedWorld`) refuses a hand-written `_rawHashValue`. It is part of PR 707, which another
  reviewer passed.
- `ca75ffd85` makes `checkReport` public behind `@_spi(Checking)`. It was `package` before. The checking path is
  unchanged.
- The rest (`638e8cb53`, `68316804e`, `9029c16dc`) touch demos, tests and fixtures only.
- The one merge, `b72e6d05b` (`hbx1gz-identity`), brings in the same hash and identity fixes.

### 1. Overflow and outside-the-graph probes, rerun at 9029c16 (cases/b)

- **WalkHall and SayHall.**
  - `send(.press)` runs the silent turns, then throws `noMatchingSuccessor`. The state it leaves is in the graph.
  - 270 seeded runs each from every check state and 400 sends each: 0 outside, 0 refused-but-changed.
  - A 4-task `MachineActor` race over 30 seeds: 0 outside.
- **Panel2.** `send` and the actor both stop with `stillRunning(100003)`.
- **Busy and SoloCounter.**
  - 0 outside, except finding 3: a run with no step drops the last outputs (15 of 1,540 runs). It is LOW and older
    than this PR.
  - The Busy actor race over 30 seeds: 0 outside.

### 3. The items left untested last time

The table compares the Swift graph with TLC, with ids `{i1, i2}` and `-workers 1`. "App" covers the seeded runs from
every state, a `send` walk and an actor race.

| Item | Model | Swift graph | TLC | App |
|---|---|---|---|---|
| `e3b37afeb`: a copies holder's switch with only sends and removals | `Board3`: copies with processes that say `began` and `ended`; the holder says `saw` or removes the copy | 5 | 5 | 1,050 runs, 400 sends, 30-seed race (658 handler calls): 0 outside |
| `a395de810`, `82b09bec6`, `94feee9d1`: id pools read alone; owned-copies holders | OwnedShift, FairShift | 10, 6 | 10, 6 | 2,100 and 1,260 runs: 0 outside. OwnedShift: 400 sends, 30-seed race: 0 outside |
| `af4a63972`, `3a4dfe07d`, `1fccc2af0`: linked copies on their own actors and mailboxes | LinkedShift | 50 / 100 | 50 | 400 sends: 0 outside. `MachineActor` race over 40 seeds, 170 sends accepted: 0 end states outside |

- My harness reported "END-OUTSIDE" for `Board` in the actor race. It was the harness's own error: it printed a
  dictionary in an unstable order. With a sorted key, the count is 0.

### 4. Model asserts (part of PR 689's support) are on this line

- PR 689's head `949d720` is not an ancestor of this line, but `9a20b4480` ("A turn that asserts runs in place") is,
  together with the gate's `Assertion` reading. Cases are in `cases/a`.
- **N1 (MEDIUM): the check traps on a false assert instead of reporting it.** Model `AsA` has a process, and its
  `@Action bump` ends with `assert(a < 2)`.
  - `checkReport` crashes ("Assertion failed") in `_checkArrivalEvaluation`, which calls `_visitSuccessors`, which
    calls `AsA.bump()` with Swift's `assert`.
  - The same action in a model with no process (AsB) is reported as `__step_assert_bump_0 VIOLATED`.
  - So the check of a process model with an asserting action dies, with no report. It is not a false pass.
- **N2 (LOW): an `extension Model { func assert(_:) }` cannot hide an assert from the check.**
  - With a no-op `assert` in an extension, in the same file (AsB) or in another file (AsC), the gate still exports
    `bump_defined == a < 3 => a + 1 < 2`, and the Swift check reports `VIOLATED`.
  - The app calls the author's no-op and runs on to `a 3`.
  - So the check over-reports, in the safe direction: the user is told the model is broken. It never claims more than
    it checked. A model that names its own `assert` should be refused, or read as a helper.

### Still untested

- Services at this head.
- `LinkedShift` under my per-step fuzz harness: I covered it with `send` and the actor only.
- The composer's own graphs for linked copies against TLC; I compared the checker's graph only.
- The `@_spi(Checking)` observer init.
- Whether the other public check entry points refuse the shapes `checkReport` refuses. That is RECHECK-546bd60f C, on
  another line.

---

# Earlier rounds at 197b9838 (kept for the record)

## Step 1 answer: no overflow, and no state outside the check (head `197b9838909f40ce626af40210ded7705b747d79`)

- **WalkHall and SayHall do not overflow.**
  - `makeMachine().send(.press)` runs the member's silent turns, then throws `noMatchingSuccessor: … w.s == 1 does not hold`.
  - The state is in the check graph: 3 states. The turns stand, as the run contract says.
  - The recursion I found at d870a6e4 is not on this line. `_ModelRun` and its `MachineRun.run` fallback are not on
    this line: holders still go through DirectRun, which declines while a member can take a turn, then
    `inputWhenQuiet`. `_runHeld` handles single models only.
- **Clock2 does not build.** On this line, a model with members needs a gate record. The gate (`swifttla-export
  --record`) refuses `C2.swift:29`: "This call can say no, and the step has already changed the model above it". With
  no record, the macro fails the build ("The macro cannot judge this model alone…").
- **Seeded app vs. graph.** WalkHall and SayHall: 270 fuzz runs each, 400 `send`s each, and a four-task `MachineActor`
  race over 30 seeds. Nothing fell outside the graph. No send that threw before any step changed the state.
- **Also checked:**
  - Panel2: `send` and `MachineActor` both stop with `stillRunning(100003)` and never take `press`.
  - Busy's run with no step that drops the last outputs (my finding 3, LOW) is present here too: 15 of 1,540 runs.
    It is older than these branches.
- **Build.** `/home/user/rev/pr646`, detached at `197b9838`. The `swift build -j 3` targets were already up to date
  (built at 07:27). The probes are compiled with `cc704.sh`, which is `cc.sh` plus `-package-name pr646`, together with
  a `SwiftTLAGateRecord.swift` that `swifttla-export --record --module probe` wrote. Cases are in `cases/w/`.

## Step 2: unreviewed changes in 704 (in progress)

**Verdict for 704 (partial): PASS with notes.** Nothing I ran reached a state outside the check. The two High
findings from my d870a6e4 recheck (the recursion) and fb86a148 (the silent cycle) are not on this line. The
actor-branch `_ModelRun` code isn't merged here.

### How I found the unreviewed commits

- `git log --no-merges origin/main..197b9838` lists 149 commits.
- I took a commit as reviewed when its SHA appears in any `review-*/*.md`. That left 93.
- This is a proxy. Many of the 93 were covered by topic reviews that named heads, not commits (review-inplace,
  review-own-process, review-linked-copies, review-struct-state, review-stutter-exact, review-no-refusal-after-write,
  review-copies-hold-members). So the list over-counts.

### Commits that change what the app or the check may do, with no review naming them by SHA

| Commit | Change | Tested here |
|---|---|---|
| `20edd6fe6` | An inside step sent as an input is refused before any turn runs. | **Yes, OK.** WalkHall and SayHall: 400 sends each, `cannotSend` with no change. |
| `72b32a69a` | In place, an input outside its `@In` values is refused. | **Yes, OK.** `Dial`: `set(0/4/-1)` and `pick(3)` are refused with no change by `send`, and with `outOfDomain` by the actor. Fuzz: 1,410 runs, 0 outside. TLC 47 = Swift 47. |
| `6efd6c1bd` | `min`, `max` and `abs` on Ints in a model. | **Yes, OK.** `Ext` mixes negatives with `min`, `max` and `abs`. The export uses `SwiftAbs` and `IF` for min and max. TLC 182 states = Swift 182 states; `zSmall` holds in both. Fuzz: 3,640 runs, and a `send` walk of 400: 0 outside. |
| `e3b37afeb` | No `default` in a copies holder's switch. | No. |
| `a395de810` | Read alone, a model gives each id parameter a pool, so its own part runs in place. | No. |
| `82b09bec6`, `94feee9d1` | Owned-copies holders as `_LinkedModel`; holder input keys. | Partly, at d870a6e4 (OwnedShift, 0 outside). Not at this head, because the fast path needs the gate record for holders. |
| `af4a63972`, `3a4dfe07d`, `1fccc2af0` | Linked copies on their own actors and mailboxes in the composer. | No. |
| `e1d1f56ed`, `7e961ec9e`, `9a20b4480`, `6a0e3b135` | `.pending` as a wait; `toggle()`; asserts in place; `isEnabled` in place. | No. Probably covered by 654, 626 and 689 under other heads. |

### Notes

- Finding 3 is older than this PR and LOW. A run that takes no step re-stores a single model's machine without its
  last outputs: Busy, 15 of 1,540 runs.
- Holders can now be built only with a gate record. To build probes, write the record with `swifttla-export --record
  … --module probe` (leave the old record out of the file list), and compile with `-package-name`. See
  `cases/cc704.sh`.

### What I did not cover

- Linked copies, services and the composer at this head.
- A full commit-by-commit mapping to the earlier reviews.
