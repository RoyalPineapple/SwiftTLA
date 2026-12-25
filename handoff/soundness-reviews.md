# Soundness reviews: handoff (25 Dec 2026)

The rule: nothing that changes what a check claims, or what the app may do compared with the check, merges until someone who did not build it has tried to break it. Reports are in `soundness/review-*/` in the project files. Each one says what was run and what was only read.

## How to compare a model with TLC
1. Put the model in a target built with the `SwiftTLAGate` plugin, so the gate judges it (layout: `soundness/review-647b/cases/`).
2. Export it: `swifttla-export <Model> [--copies name=N]`. This writes `.tla` and `.cfg`.
3. Run TLC with `java -cp tla2tools.jar tlc2.TLC -workers 1 -config X.cfg X.tla`. Keep the cfg's own `CHECK_DEADLOCK`; never add `-deadlock` by hand. For graphs, add `-dump dot,actionlabels`.
4. Compare states, edges and every verdict with `#check`, with the composer (`LinkedComposition`), and with app runs (value and `LinkedActor`, many seeds, each step checked against `#check`'s graph). Where the sides disagree, write a small twin from the authored Swift's meaning and see which side it matches. Count wrong "held" above all.
5. Mutate the code under review to check that your tests notice.

## Open, blocked or queued
| Item | Commit | Verdict so far | What clears it |
|---|---|---|---|
| Composed Checker temporal stage | 6fdd0f41 | BLOCK MEDIUM. Under a user view, "violated" can come from an unfair loop (ViewLabel). R2b LOW: the first trace differs when the first finding crosses the budget (Explore.swift:157/164). | Under a view, report violated as unavailable, or replay each move by its labelled action. Set `window` before `arrival.safety`. |
| PR 696, refinement claims | 6fdd0f41 | BLOCK. Crash at body.swift:352/420 (`conditions[property]!`) under a constraint or view. With constraints, 12 wrong held (states turned away are never checked). | Skip the force unwrap. Map and check each turned-away step. |
| `#oneOf` in place | b46dc3aa | BLOCK, a new regression. In PickTalkDesk, a member turn that picks and is refused is read as "can't move" (RunToCompletion.swift:56-62), so `send` leaves the check in 240 of 2000 runs. | Pick inside the refusal catch, or retry. Add PickTalkDesk as a test. |
| Export idle guard | 63d24136 | Guard and graphs right. MEDIUM: NoUnacceptedMessage raises a false alarm while an owned member is busy. | Write the idle guard as an antecedent in NoUnacceptedMessage, then recheck only that change. |
| Receive guard per message | 2a9cdfa8b | Queued. | Check T_LC_Uneven against TLC strictly, and that the 4 re-recorded graphs differ only in field order. |
| Mixed holders | d86fbed0 | BLOCK, two HIGH. `receive` lacks the idle guard (ModelReader.swift:1529-1562). An own step resets owned members (SwiftEmitter+Held.swift:223-227). | Fix both, then rerun C3/C4/C5/C7/C10 against TLC. |
| PR 691, refusals after writes | 13f0dc6 (PR 701) | The first head was BLOCK HIGH: a nested or shadowed absence proof. The fix is unreviewed. | Recheck PR 701. |
| PR 706, send counts | aae80e40 | PASS. Older HIGH: a compiler-written turn that sends is bounded by the most of any step (SwiftBackend+System.swift:1488-1497). | Count such a turn from its own `Stmt.mostMessages`. |
| Copies holding owned members | 8a16cfe | PASS. F3 MEDIUM: removing a copy that took a link throws memberMismatch. | Fix F3, and add a shape that removes a copy. |
| Mailbox room waits | study | Today, TLC and `#check` pass real circles of full mailboxes (L_PingT and others). Report: `review-room-rule/`. | Add a per-mailbox stuck-set invariant. Take copy room out of `*_takes`. |
| Queued, not started | PR 682 8c230b81, PR 710, gate eda29603f, PR 672, PR 690, app entry points, `#check` from the composer | none | Review each as above. |
