# PR 704: the composer's linked-copies graphs vs TLC

Head: `699ad4bde` (claude/project-thread-hvng2x; the head moved on from 9029c16). Worktree /home/user/rev/pr652,
detached; the saved local diff was empty. Built with -j 3.

## Verdict: PASS with notes

**Graphs.** Wherever the composer accepts a linked-copies shape, its graph equals TLC's on the export: states,
labelled edges up to naming, and copy ids up to renaming.

**App.** It never reached a state TLC lacks. Its one failure is a named stop (`noRoomForCopy`), and the gate keeps
a holder's changes from landing before that stop.

**Notes:**
- Nine shapes that this line lists as not yet composable **crash the composer** (index out of range) instead of
  being refused.
- Two of my earlier findings are present here: hasRoom always true, and the circular room wait.

## Method
- **TLC graphs.**
  - swifttla-export at 699ad4bde was run on each shape with `--copies ms=2`.
  - TLC was run with `-workers 1 -dump dot,actionlabels`, and the dump was converted to the fixtures' `.graph`
    form (`dot2graph.py`).
  - For all 15 shapes that have fixtures, the regenerated graph equals
    `Tests/Fixtures/CompositionShapes/<name>.graph` line for line, apart from TLC's `Terminating` self-loop, which
    the fixtures leave out. So the fixtures are TLC on this line's export.
  - Probe graphs came from the same pipeline, run with NoUnacceptedMessage and NoStuckMailbox removed so that TLC
    explores everything. Verdicts come from a separate run with the full cfg.
- **Composer.**
  - A local test target file (`Strict704Tests.swift`) builds `LinkedComposition(composing: start._systemModel(),
    inputs:)` over the generated conformance.
  - Inputs are every input at the start (as OneModelProtocolTests gives them) plus, for the probes, `poke` and
    `cycle` with each id, so every input is tried in every state.
  - It compares with `StrictShapeGraph` (my 462c33c comparison): labelled edges with arguments stripped, copy ids up
    to a per-type bijection, and message contents. It also reports the unlabelled and lengths-only verdicts.
  - Runs were serial, with a skip list for shapes that crash.
  - The local files were removed afterwards and Package.swift restored; `git status` is clean.

## Results

| Shape | Composer | TLC | Strict |
|---|---|---|---|
| T_LC_NNN | 16 / 24 | 16 / 24 | **matches** |
| T_LC_PNN | 25 / 40 | 25 / 40 | **matches** |
| WL_LC_NNN | 33 / 51 | 33 / 51 | message spelling only: `add` is `<<M_x2>>` in the composer and `[id\|->M_x2]` in TLC (lengths=matches) |
| WL_LC_PNN | 46 / 75 | 46 / 75 | message spelling only (as above) |
| T_LC_PNA, WL_LC_PNA | refuses (`LinkedComposition` nil) | 113, 158 | not compared |
| T_LC_NNS, T_LC_PNS, WL_LC_NNS, WL_LC_PNS, WO_LC_NNN/NNS/PNA/PNN/PNS | **traps**: `Fatal error: Index out of range`, LinkedComposition.swift:309 (`state.values[front.receiver]`) | 16–136 | not compared |
| H_Poke | 81 / 198 | 81 / 198 | **matches** |
| G_Ping | 36 / 72 | 36 / 72 | **matches** |
| G_PingT | 72 / 216 | 72 / 216 | **matches** |
| G_LPingT (ordinary `@Linked`) | 10 / 20 | 10 / 20 | **matches** |
| H_Ask, H_Ask2 | refuses (M_PNA awaits a given link) | 339, 730 | not compared |

These are the shapes OneModelProtocolTests lists here as supported: T_LC_NNN, T_LC_PNN, WL_LC_NNN and WL_LC_PNN.
All four match, two of them up to one message spelling. That spelling is the same WL_ add-message split I found in
the strict comparison (PR 699).

## Findings

### 1. The composer traps on the nine "not yet" shapes instead of refusing them — medium

- **Which shapes:** copies given a link by their holder (NNS, PNS) under T_ and WL_, and every WO_LC shape.
- **What happens:** `explore()` crashes the process at LinkedComposition.swift:309. A message in a queue names a
  receiver number past `state.values`.
- **What should happen:** PNA shapes are refused cleanly (`init?` returns nil). These nine should be too.
- **Severity:** a crash, not a false pass. I did not check whether a user's `#check` can route such a model here.
  If it can, the user gets a trap instead of a gap message.
- **Repro:** `linked-copies/Strict704Tests.swift` with `STRICT704_SKIP` empty.

### 2. Earlier findings on this line

- **hasRoom always true: present.**
  - `LinkPort(copiesIn:)` has `hasRoom = { _, _, _, _ in true }`, and there is no `LinkCopyRoom` on this line.
  - A send to a full copy reaches `put`, returns `.noRoom`, and the system stops.
  - App (the hand-wired H_Poke holder): `add, poke, poke` gave **STOP noRoomForCopy(top) in 300/300 runs**;
    `add, poke` settled in 300/300.
  - The check's graph (H_Poke, 81/198, equal to TLC) has the second `poke` waiting. So the app stops where the check
    says the step waits: a liveness and usability gap, not an unsound state.
- **Stale answer to a reinserted copy: not reachable here.**
  - H_Ask and H_Ask2 (and every PNA shape) are refused by the composer, so the retired-call path is never composed.
  - There is no `retireCalls` in LinkedComposition on this line. The finding comes back when PNA copies become
    composable.
  - TLC on the export: H_Ask 339 states and H_Ask2 730, with no invariant violated. The only TLC error is deadlock
    at the model's end, where a reinserted copy waits for a ring that never comes.
- **Circular room wait: present.**
  - G_Ping and G_PingT graphs equal TLC's, but the verdicts differ:
    - TLC fails NoUnacceptedMessage on both, because copy room sits inside the delivery's `_takes`.
    - The composer reports G_Ping as stuck 1 / unaccepted 0, and **G_PingT as clean** (stuck 0, unaccepted 0).
  - 66cd1e467's fix (a handler send with no copy room counts as refused) is not on this line.
  - Over an ordinary `@Linked` link (G_LPingT), both TLC and the composer are silent: 10/20, no error. That is the
    older ordinary-link gap from RECHECK-66cd1e467.

### 3. Can the app reach a state TLC doesn't have? Not found

- The only app failure is the named `noRoomForCopy` stop.
- `put` returns `.noRoom` before anything is committed, so the stop could only leave a changed holder if the step
  wrote before its send.
- This line's gate refuses that: G_Out (`outputs.poked()` before the send) and G_Helper (a mutating helper) are
  refused with `sendAfterAssignment`, and G_Echo (a handler write before the send) with "`try #when` comes before
  the first assignment".
- So the holder's value at the stop is one the graph has.
- Not run: a hand-wired holder that writes before sending. Only a hand-written conformance can do that.

## Not covered
- App-vs-graph replay for the generated holders. This line has no generated `LinkCopies` wiring, so the app runs are
  hand-wired, as before.
- The nine crashing shapes and the PNA shapes against TLC through the composer, because there is no composer graph
  for them.
- cc704.sh was not used. It links pr646's objects, so I ran the probes inside this line's CompositionShapeTests
  target instead, where the gate plugin writes their records.

## Files
`review-704/linked-copies/`:
- `Strict704Tests.swift` and `StrictShapeGraph.swift` (the harness).
- `probes/` (H_Poke, H_Ask, H_Ask2, G_Ping, G_PingT, G_LPingT, App704).
- `graphs/` (TLC graphs of the probes).
- `dot2graph.py`.
- `strict704-run1.txt` (start-state inputs only, with crash markers) and `strict704.txt` (the final run).
