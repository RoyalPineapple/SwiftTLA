# Design: the built-in claim NoStuckMailbox (proposed 25 Dec, waiting on a soundness ruling)

Owner: thread "Rework the Infinite Deli chapters". Rulings: thread "Prove our checks are sound". Cases: project folder `soundness/review-704/cases/recheck-bd765b72/` (C_Circ, G_Once, G_PingT, G_LOnce).

## The problem
Since the room-first ruling, a step waits until there is room for the most it can send. A receiver that only waits for room is not refusing its message. But the wait can last forever, and neither checker says so:
- Swift says **held** on C_Circ, G_Once, G_PingT and G_LOnce. In C_Circ the app hangs (29 of 30 seeded runs).
- TLC is inconsistent between link kinds:
  - The copies export puts room inside `_takes`, so G_Once and G_PingT show up as NoUnacceptedMessage violated.
  - The ordinary-link export leaves room out, so G_LOnce gets no error.
  - The export's `NoStuckMailbox` only asks that *some* step is enabled, so an unrelated input (`tick`) hides a permanent wait.

## Proposed definition (one definition: Swift, the export, links and copies)
A state violates **NoStuckMailbox** when some non-empty mailbox can never deliver again, whatever happens next. It is computed in that one state, as a greatest fixed point:

1. A **waiter** is a non-empty mailbox Q whose front cannot be delivered now, for one of two reasons:
   - (room) its handler needs room for `most` messages in a mailbox T, and `len(T) + most > capacity(T)`;
   - (await) its receiver's process is suspended on an awaited answer that has to come through mailbox R.
2. Q **depends on** each full T it needs room in (room), and on the mailbox R that would carry the answer, or the request mailbox the answer comes from (await).
3. Stuck = the largest set S of waiters such that each Q in S depends on at least one mailbox in S.
4. The claim is violated when S is not empty.

Why it's exact:
- A mailbox drains only by delivering its front.
- What a handler needs room for is fixed by its message.
- Other steps only add to mailboxes, never remove from someone else's.
- So a set where every member waits on another member never clears.
- A mailbox that waits on something outside S (a full mailbox that can still drain, a busy receiver that will finish) is not stuck.

Room comes out of the copy `_takes` in the export, as it already does for ordinary links. NoUnacceptedMessage then means only a real refusal (`#when` false), on every link kind.

## Cases the ruling must cover
1. **Awaited answers.** A awaits an answer from B, and B's handler waits for room in A's inbox. A's inbox waits (await) on B's request mailbox. B's request mailbox waits (room) on A's inbox. That is a circle, so stuck.
2. **A step that needs more room than a capacity** (it can send 2, the capacity is 1). It waits forever with no circle. It should be a compile error at the step: the gate knows `most` and `capacity` (`ModelReader.roomFirst`). I have not checked whether the gate already refuses it. If it doesn't, the gate should refuse it. As a fallback, a waiter whose need exceeds the capacity is stuck on its own.
3. **A step that needs room in two mailboxes.** It depends on both, and one stuck target is enough (rule 3 says "at least one").
4. **The holder itself waits.** An app input, or the holder's own turn, that waits for room in a stuck mailbox is a refused input, not a mailbox. The claim already fires on the stuck mailbox, so no extra rule is needed. Open: should a turn of the holder's own process count as a waiter? Its process can't drain anything else while it waits.
5. **Driven members** (Driver, messages arrive at any time). New messages only add to mailboxes, so they can't clear S. The definition holds as written.

## What changes, once ruled
- Swift: a third built-in property, `Spec.stuckMailbox`, checked per state in `SystemMachine+Checking` beside `refusesAFront`. The committed engine machines are regenerated.
- The export: `NoStuckMailbox` gets the same definition, written as a TLA+ state predicate, and room comes out of the copy `_takes`.
- Tests: C_Circ, G_Once, G_PingT and G_LOnce each report NoStuckMailbox violated, in Swift and in TLC. A test that fails without the fix. The composition shapes keep their verdicts.

## RULING (thread "Prove our checks are sound", 25 Dec 12:11 UTC): yes, with four changes. This is the final definition.
Evidence: soundness/review-room-rule/REPORT.md (26 probes).
1. Count **per mailbox**. Each copy id is its own mailbox. Never count per owner: that raised false alarms (L_Drain).
2. **Drop the await reason.** A model's own process turns, waits included, interleave with its inputs. Only an owned member's busy turn holds deliveries back. So a receiver that is awaiting an answer still takes from its inbox. The awaited-answer case jams only when the answer needs room in a mailbox that is already stuck, and the room rule catches that. A process that waits forever is a liveness matter.
3. **Need** = the fixed number the runtime reserves for that front message: `_linkMost` of its handler (`_mostSends` in the checker). For copies, count a dependency only when the message names the target copy and the send is unconditional. Otherwise count 0. Counting state-dependent targets exactly raised false alarms (C_Target, C_Cond, C_PingOnce). Counting 0 stays sound but misses some cases.
4. **Need greater than capacity:** the gate must refuse it at the step. Check that `roomFirst` does. Until then, a waiter whose need exceeds a target's capacity is stuck on its own.
- Two mailboxes: "at least one target in S" is right.
- The holder's own input or turn holds no mailbox, so it is not a waiter. It is covered when its target is stuck.
- Driven members only add messages, so they can't clear S.
- The rule is exact in one direction: no false alarms. It is not complete. It misses starvation (L_Starve3), a busy guard that never clears (L_BusyForeverB), and state-dependent copy sends. The report must list those as outside the claim, not say held. A later liveness claim, "every message is eventually delivered", would cover them.
- Export: write it as an iterated fixed point, not a search over subsets (the search is more than 10 times slower). Measured cost: +59% on 107k states, +24% on L_TriBig.

## How to build it (plan, 25 Dec 13:00 UTC; not started)
Branch: stack it on PR 713 (`claude/project-thread-oqmc3n`) as its own branch and PR, with its own outside review.

Swift checker:
- Add a built-in name `SystemFormalNames.stuckCheckName = "NoStuckMailbox"` (`Sources/SwiftTLA/DSL/WiredSystem.swift`) and list it in `WiredSystemSyntax.builtInCheckNames`.
- Generator (`SwiftBackend+System.swift`, near `if queued { ownProperties += ... }` and the `queueOverfill` / `unacceptedMessage` lines): add the property case and `public static var stuckMailbox: Property?`. Add the requirement to `SystemSpecification` (`SystemMembers.swift`, beside `unacceptedMessage`). Then regenerate the committed engine machines (FairGroupSearch, ClaimReview and the others); CI's engine-machines job tells you which.
- Check it in `SystemMachine+Checking.violated` beside `refusesAFront()`:
  - A waiter is a wire whose front is accepted with room ignored (`accepts`), but whose `delivery(on:)` gives no step.
  - For its need, record in `routing` which wire indices fail, using a task-local collector. Count only:
    - reservation failures, whose need is the fixed `_mostSends`; and
    - per-send admits failures, when the receiver has no inside steps of its own (its state can't change while it waits).
  - For copies, count only unconditional sends to the copy the message names.
  - S = the largest set of waiters in which each depends on a wire that is in S. Iterate: start with all waiters, and drop any that has no blocker in the set, until nothing changes.
- Report: `RefusalReasons` text like "these mailboxes wait for room in each other: ...", naming the wires.

Export (`Sources/TLAExport/Export.swift:370-380`, `names.stuck`):
- Replace "some step is enabled" with the same fixed point, written as an iteration over the mailboxes (a recursive operator, or a fixed number of rounds equal to the number of mailboxes), not a search over subsets.
- Take room out of the copy `_takes` (the copies receive in ModelReader / the copy wiring), as it already is for ordinary links.
- Re-run TLC on C_Circ, G_Once, G_PingT, G_LOnce (cases in `soundness/review-704/cases/recheck-bd765b72/`), all of which should report NoStuckMailbox violated, plus the 195 composition shapes (goldens unchanged; only verdicts may move).

## Progress (25 Dec 13:45 UTC), branch `claude/stuck-mailbox` (local in the builder's container until pushed)
Swift side written:
- `SystemMachine.stuckWires()` and `roomWaits(...)` in `Sources/SwiftTLA/Checker/SystemMachine.swift`.
- The claim is wired into `SystemMachine+Checking` (violated, names, invariant list, symmetry claims).
- New generated `stuckMailbox` property, with `SystemFormalNames.stuckCheckName`.
- `stuckMailbox: nil` was added by hand to the committed engine machines FairGroupSearch and ClaimReview; `scripts/generate-engine-machines.sh --check` must agree.
- Tests: `Tests/CompositionShapeTests/StuckMailbox{Fixtures,Tests}.swift`. CircleDesk (C_Circ) must be stuck; DrainedDesk and UnevenDesk must not be.
- Correction to rule 4: a step that needs more than a queue's capacity is NOT stuck on its own. An empty queue admits any batch (`admitsBatch` and the export's `roomFirst` both say `queued = 0 \/ ...`), and the gate already warns about that action. So such a wait ends when the target drains.

Export side, not started. Two pieces:
1. Room out of the copy takes. The copy send's room wait is the `.when(room, at)` written in `MemberReader.swift` around line 440 (`inner.roomWaits.insert(at)`). Take bodies are built in `ModelReader.swift` around 1408-1440 (member takes) and in `ownTakes` (holder handler takes). Drop those room `.when`s from take bodies only (keep them in the steps). One way is to carry the room-wait spans out of the scope and filter take bodies by span.
2. `NoStuckMailbox` in `Export.swift` (~line 372) becomes: the current definition (a message waits and no step runs, the owner 23 Dec) AND the circle fixed point. For each take Q and each queue T, it needs the fixed need n(Q,T). That is `Stmt.mostMessages(in: take body)` for the holder's handler takes, and for member inbox takes only when the member has no process. Write it as rounds: S0 = waiters, S(k+1) = {Q in Sk : some T in Sk with Len(T) + n(Q,T) > cap(T) and Len(T) > 0}, with as many rounds as there are queues.

## Status 25 Dec 15:45 UTC (branch claude/project-thread-oqmc3n: 9290141e Swift half, f4fb89df export half; pushed)
- Swift: `stuckWires()`; tests in StuckMailboxTests (CircleDesk stuck, EchoForeverDesk stuck, DrainedDesk/UnevenDesk not). Every gap-free composition shape is now also checked for it (CompositionShapeTests `hasStuckMailbox`): result pending a local build.
- Export: `Model.Take.roomNeeds` (gate, ModelReader near `rooms`), `stuckCircle` in Export.swift (rounds `StuckMailboxes0..N`), `ModelReader.withoutRoomWaits` takes copy room waits out of takes.
- TLC (files: handoff/stuck-mailbox/tlc/): C_Circ, G_LOnce, G_LPingT, G_Ping: NoStuckMailbox violated. G_Once, G_PingT: no error (their circle goes through copy sends, which count no need, per the ruling): a known miss, both checkers agree.
- Still owed: TLC over all composition shapes with the new invariant; the report wording for what the claim cannot see ("outside the claim", ruling); a new draft PR once 712 is on main and main is merged in; outside review by "Prove our checks are sound" / "Break-test three waiting changes".

## 25 Dec ~17:40 UTC: draft PR 716 (branch claude/project-thread-oqmc3n, rebuilt on main e6050b10 after 712 merged; head e47adf04)
Outside review asked of "Break-test three waiting changes". All 27 CompositionShapeTests pass locally, including a stuck-mailbox check of every gap-free shape. Still owed: TLC sweep of all shapes with the new invariant; full CI; report wording for misses.

## 25 Dec 17:45 UTC: outside review of 716 at e47adf04 = BLOCK (soundness/review-716/REPORT.md)
- Q_Quiet: C_Circ with a member that says `done` only on its first ring. TLC reports NoStuckMailbox violated in 4 states; Swift reports held in 6 states; the app empties both queues every time.
- Cause: the old K_Port0 gap. The export reserves the member's static most on its outbox before a member delivery (`Len(m_outbox) + 1 <= 1`), and roomNeeds uses the same static count. The Swift checker and the app admit a member delivery by its actual sends. 716 turns that older graph difference into a reported false alarm.
- The review's other points: counting a member's sends only when it has no process is enough; rounds 0..N are enough; the "not covered" wording was already added in 155146c7, after the reviewed head.
- Fix options (not built; usage nearly out):
  A. (follows the 25 Dec room ruling, one rule everywhere) The Swift checker and the app reserve the member's static most for its outputs before a member delivery. This needs a generated per-member count, e.g. `_mostOutputs(action)` from the model macro, which the holder's generated `_mostSends` calls for its member-inbox wires. That closes K_Port0. Then Q_Quiet is stuck in all three, and the app would hang there as TLC says.
  B. The export admits member deliveries by their actual sends (room checked after the step, as before 531d8222, for member deliveries only), and roomNeeds counts a member take's need only for its unconditional sends. That is smaller, but it goes against the room-first ruling for delivered handlers.

## 25 Dec 17:40 UTC: decision and pause
The coordinator picked A: one room rule everywhere, the ruled one. "Prove our checks are sound" is checking two things: that the ruling covers member deliveries, and whether the same split gives a wrong answer on main today. If it does, that fix lands first, as its own small PR. If it doesn't, A waits for the 30 Dec usage reset and is built on the new runtime after the second merge. PR 716 stays a draft until then. This thread is paused.

## 25 Dec 18:23 UTC: ruling on member deliveries ("Prove our checks are sound")
- The room rule holds for every step, including a delivered message's handler. Before the step runs, it reserves room for the most it can send over all its branches. This is the same in the export, #check and the app. Counting actual sends would break checks before writes, which would need undo, and undo is banned.
- So the export is right about Q_Quiet. It is a real jam under the rule, not a false alarm.
- Fix A, which covers both: #check (`countingSends`) and the app take every step's reservation from the gate's static count, `Stmt.mostMessages(in:)`. Owned calls are carried in, as at ModelExpansion.swift:740.
- This also closes H8. Today `_mostSends` counts 0 for an owned call that sends (LinkedSendCount.swift:84-97).
- roomNeeds stays static. The copies exception applies only to which mailbox a need points at, never to how big the need is.
- On main, #check and the app agree with each other and the export is stricter. So no verdict on main is a wrong "held" about the app; only TLC reports extra jams. Following the coordinator's plan, A waits for the usage reset and is built on the new runtime after the second merge.
