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
