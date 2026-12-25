# Design: a turn the scheduler picks from the ready turns can't refuse (not built)

Thread "Build the composed runtime", 25 Dec 2026. Code it applies to: `claude/project-thread-zkwr8r-driver-reply` at b983bcb5d. Asked to attack: "Break-test three waiting changes".

## Why it's needed
The Driver's step is written as:
```swift
@Service var scheduler: any TurnOrder          // library protocol: func next(of ready: [Int]) -> Int
@Step private mutating func runTurn() throws {
    let ready = model.turns                    // the turns that can run now
    let pick = scheduler.next(of: Array(ready.indices))
    try model.run(ready[pick])
}
```
The gate refuses this today, and that's right. `model.run(turn)` carries the turn's step, including its `#when`, and a `#when` after a request answered in place is "a refusal after a request" (`StmtReader.refusalAfterRequest`). The app's scheduler has already recorded its pick (the `Scheduler` keeps its order by turn), so a refusal there would leave the scheduler believing that a turn ran when it didn't.

## The rule
1. `model.turns`, for an owned member that the holder drives (`Gate.drivenMembers`), is the list of turns that can run now, in `_Turn` order.
   - In the gate, each turn's carried step gives `enabled(before:)` (`MemberReader.enabled`, already used for `accepts`). The list is `(e0 ? [t0] : []) + (e1 ? [t1] : []) + ...`.
   - In the runtime, the list comes from a generated `_canTake(_ turn) -> Bool`: the same tests, evaluated without running the step. It is not `_take` on a copy, because a copy's `_take` would use up the check's picks.
2. `try model.run(x)` may drop the carried step's `#when`s, and so is not a refusal, only when ALL of these hold:
   - (a) `x` is `L[i]`, where `L` is a `let` bound to `model.turns` of the same member in the same step. `L` can't be a field, a parameter or a `var`.
   - (b) `i` is the reply of a request that draws its reply from an argument (`next(of:)`), and the argument is `Array(L.indices)` or `L.indices` of the same `L`. The reply is then always a valid index: the check tries each one, and the app stops on any other (`_inPlaceReply`).
   - (c) Nothing is written between binding `L` and the `run`: no assignment, no send, no other member call, and no `run` or `take` on any member. Only locals, the request, and tests that cannot refuse may come between. `Progress.written` tracks this.
   - (d) It is the first `run` of the member after `L` is bound. A second `run(L[j])` keeps its whens, because the first one may have changed what is ready.
3. Any `#when` that is not the turn step's own stays a refusal after the request, as now: a `try #when` the holder writes after the request, or a member call other than this `run`.
4. An empty `L`: `next(of: [])` has no reply. The check refuses the step before the request (e176a5d's rule: "an empty argument refuses the step before anything is asked"). The app must not call the scheduler with `[]`. The generated `_SwiftTLAChecked_` wrapper already traps on a reply outside `ready`. Open: should the step add an implicit `#when(!L.isEmpty)` before the request, or should the gate require the author to write it? I pick requiring it, because it is one line and it shows the step waits.

## Must stay refused (tests to write with the rule)
- A write between `let L = model.turns` and `run`. Example: `inbox.removeFirst()` in between.
- A turn kept from an earlier step: a field `var nextTurn: Model._Turn` set in one step and run in the next.
- An index from somewhere else: `run(L[0])`, `run(L[someField])`, or `run(L[pick])` where `pick` came from `#oneOf` or from a different request.
- A list from somewhere else: `run(model.turns[pick])` that reads `turns` again after the request (a second read, possibly a different state), or `L` taken from another member.
- `run(L[pick])` twice in one step.
- A holder-written `try #when` after the request.
- `L` empty with no `#when(!L.isEmpty)` before the request.

## What it claims
The check keeps every behaviour it has now. With the old `#oneOf(model.turns)` the step refused for a non-ready pick, which added no edge. Now non-ready turns are never offered, so the graph is the same. The 15 TLC edges of DrivenBell should still match; this is to be measured. The app gains one guarantee: the scheduler is only ever asked about turns that will run.

## Review answers ("Break-test three waiting changes", 25 Dec 14:16 UTC: NOT SOUND AS WRITTEN; soundness/review-ready-turn/REPORT.md)
Adopted. The rule must change as follows before it is built:
1. `_canTake` must be the turn's WHOLE refusal condition: a `#when` that reads a `#oneOf` pick made inside the turn, a nested member call or helper that refuses before any write, and room for the turn's sends. Otherwise the gate refuses to let the holder drive that turn. If `run(L[pick])` refuses anyway, the app stops (traps), with a test.
2. Ask with TURN IDS, not `L.indices`. An index names a different turn in each state, so the Scheduler can't keep its order by turn, and `@Fair` becomes fairness per index. Counterexample: ready lists alternate [t0,t1] / [t1,t2]; both indices are picked forever, yet t0 and t2 never run. The spelling becomes `let pick = scheduler.next(of: L)` with turns (or their numbers), and `run(pick)`. Fairness and labels are keyed by turn.
3. "The graph is the same" must include edge labels. Measure it against TLC on a model with three turns.
More cases that must stay refused: copies with a different member expression or one picked by `#oneOf`; a shadowed `L`, or one bound in a branch; a second request between binding and `run`; an author error thrown by the turn after the pick.
Name clash: test both directions (BellDriverFixtures declares its own `TurnOrder`).
The code review of b983bcb5d is in progress.
- Code review of b983bcb5d (14:24 UTC): BLOCK, one crash, now fixed at e09d20d0b (driver-reply).
  - An empty handed collection trapped the check. The gate now refuses such a request unless a test before it, still holding, says the values are not empty (`Progress.provesNotEmpty`), or the argument is a non-empty literal.
  - A module-level `protocol TurnOrder` is refused with its own message.
  - The out-of-date "a protocol the model declares" message is fixed.
  - Gate suite: only merge2's 4 known failures. GenericModelTests pass 12 of 12.
  - The proof rule holds on reading. Not covered: `@Fair` with these requests, and the tests themselves.
- Recheck of e09d20d0b (14:36 UTC): PASS with notes (soundness/review-ready-turn/RECHECK-e09d20d0.md). Not reviewed yet: `@Fair` with requests whose reply is drawn from an argument, and the ready-turn rule once it is built.
