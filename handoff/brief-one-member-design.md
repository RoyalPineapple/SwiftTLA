# Brief: one kind of member, and the composition rules written once (design only)

For Codex. Written 26 Dec 2026, at the owner's request. **Deliverable: a design document, no code.** It must not
collide with PR 717 (the second merge) or with the composed Checker branch (PR 672), which are landing now.

## The problem

Today the rules for how models talk to each other are written four times. Each copy was written by hand from rulings
made in prose:
1. **The TLA+ export:** `GateCore/ModelReader.swift`, the receive, answer and room guards.
2. **The old system machine:** `SystemMachine`. It is deleted at the switch.
3. **The composer behind the composed Checker:** `Checker/Links/LinkedComposition.swift` and `LinkedComposable.swift`.
4. **The app's actors:** `Runtime/Links/LinkedActor.swift`, `Mailbox.swift` and `LinkCopies.swift`.

On top of that, owned members, linked members and copies are separate code paths in each of them (answers 5d and 11):
- Fairness is worked out per kind of member.
- Copies have their own numbering, room rule and send counting.
- The composer flattens the tree into leaves.

**Most wrong "held" results found by outside reviewers since 23 Dec came from gaps between these copies, not from bugs
inside one of them** (answers 2c and 7). We want this fixed by construction.

## The goal

1. **One kind of member that nests to any depth.** A holder is itself a model with the same interface as anything it
   holds. A parent never needs to know how a member is composed inside.
   - "Owned", "linked" and "copies" become, as far as possible, choices about *who delivers and when* (the holder
     inside its step, or a mailbox at any time), not separate features.
2. **The composition rules written once, as a SwiftTLA model.** That covers mailboxes, room, delivery, scheduling of
   ready turns, awaited replies, and copies coming and going.
   - The check explores the product of it, the app runs it, and the TLA+ export is derived from the same definition or
     tested against it on every shape.
   - It is checked by SwiftTLA and by TLC like any engine model.

## Decided: build on these, don't reopen them

The owner made each of these decisions. The project's ten principles (AGENTS.md) apply throughout.
- **The author's struct is the state,** for the app and the checker. There is no second state type.
- **A refusal after a write is a compile error.** No undo, no rollback.
- **One `Refusal` type,** with typed throws. `try #when` sits at the top of a step.
- **Room first:** a step runs only when every mailbox it can send to has room for the *static most* it can send,
  counted by the gate. Delivering an awaited request also reserves room for its answer.
  - The same static count must be used by the check, the app and the export. A mismatch here was the PR 716 / Q_Quiet
    break.
- **Messages arrive at any time for a member the holder drives** (`Gate.drivenMembers`). The reason: concurrency and
  actors are a main reason to use the product, so the checks must cover what real actors do, including messages
  mid-work, full mailboxes and any delivery order.
- **"The app cannot do anything the checker can't, but the checker can do a bit more."**
  - The same between app and check: the author's steps, what crosses a wall, mailbox sizes and fairness.
  - May differ: scheduling, locks, in-place state and bookkeeping.
- **Fairness:**
  - An unmarked process is weakly fair, and the runtime keeps that promise. `@Fair(.strong)` means strong fairness.
  - An action with no mark carries no promise.
  - Strong fairness across actors is refused by the gate today.
- **The scheduler is a `@Service`** (`TurnOrder`, `next(of:)`). It is asked only with turns that will run, **by turn
  id, never by index**. It is oldest first, the order is kept by turn, and a turn that leaves keeps its place.
- **All of a step's sends are published atomically,** under one lock held from the room read to the last put.
- **The checker imports the runtime,** never the reverse. The engine is generated to checked-in Swift at a fixed
  point.
- **No slow path and no fallback.** Each replacement deletes what it replaces.
- **Wiring is exhaustive and explicit.** Every member output is wired, passed through, or ignored by name.
- **Services are supplied once at the top,** by the app's one gateway.
- **Generated, never hand-written,** stand-ins and replies.
- **The runtime's live state has one `~Copyable` owner.** Author models stay plain structs.
- **Value swaps must work on the composed Checker before `#check` switches** (answer 1d).
- **Never say "proven".** Say "checked on every graph up to N" or "matches TLC on this list".

## Already designed: start from it

- **The Driver** (answer 15.2; `composed-runtime.md`; branch `claude/project-thread-zkwr8r-driver-reply` @ e09d20d0b):
  `Driver<Model: LinkedModel>` = the owned model, stepped in place, plus an inbox, a scheduler service, a `deliver`
  step and a `runTurn` step.
  - DrivenBell's composer graph equals TLC's: 12 states and 15 labelled steps.
- **The ready-turn rule** (`ready-turn-rule.md`) and its review: `_canTake` must be a turn's *whole* refusal
  condition, and the scheduler is asked by turn id. Built: no. Its fixes are listed.
- **The smallest missing primitives** (answer 15.4):
  1. `model.ready`.
  2. Room the Driver's guard can read, for example a `links` service answered by the product and valid until commit.
  3. A Driver over a model with linked members or outputs.
- **The stuck-mailbox claim** (`stuck-mailbox.md`, with its ruling): one definition per mailbox, as a greatest fixed
  point over room waits. A need larger than a capacity is refused at the step.
- **The approaches that failed** (answer 15.5). Don't rediscover them.

## Counterexamples the design must survive

The cases live in the private support repo, at the same paths as the project folder. Each must come out the way TLC
and a hand count say:
- **Atomic publish** (PR 595): sends published one mailbox at a time made the app reorder and refuse at capacity ≥ 2.
- **The busy rule** (OwnTick, merge 2 review): a holder's own turns counted as busy in the check but not in the app.
  This gave a wrong "held".
- **Circular full mailboxes** (C_Circ, G_Once, G_PingT, G_LOnce, L_PingT, L_Drain; `soundness/review-704/`,
  `review-room-rule/`): `#check` says held and the app hangs.
- **Static against actual counts** (Q_Quiet, `soundness/review-716/`).
- **Room for an owned member's own turn** (QHost, `soundness/review-merge2/recheck-7b63/`): 5 states against TLC's 4.
- **Receive guard per message** (GOwnHold, GHandler, GLinkHold; `review-copies-hold-members/`).
- **Copies:** removal and reinsertion in one step (T_LC_Reopen), uneven sends (UnevenSends), and the room for sends
  to a copy (H_Poke, H_Ask).
- **Ready turns by index starve** (the [t0,t1]/[t1,t2] case, `soundness/review-ready-turn/`).
- **The scheduler forgetting a departed turn** breaks strong fairness for re-paired copies
  (`soundness/review-684/`).
- **The S2 walk from answer 15.4:** Inventory's `receive` is not an edge while its answer fills the outbox; the
  answer step sends nothing; the continuation is a later turn.
- **The 195 composition shapes** (`Tests/Fixtures/CompositionShapes`), and the strict comparison with TLC.

## Open: the design should propose an answer to each

1. **Can owned, linked and copies really be one member** that differs only in delivery? Where does that break?
   Two places to look: the holder-runs-it rule for driven members, and the idle guard for owned members.
2. **Does a member's fairness carry into its holder?** Today a member's own `@Fair` promises nothing inside a holder,
   which mirrors the export. What should it mean under nesting?
3. **Field and claim names must not change when a model gains a member.** Today `role.self.x` appears and claims are
   named by path. That breaks progressive disclosure (answer 12).
4. **Should replies keep sharing the answering actor's outbox,** as today, or get one slot per await site? The second
   is a semantic change. It must move the export, the check and the app together, after an outside review.
5. **Is the product generated from the Drivers, or interpreted by one library model?** Either way, how is the TLA+
   export kept from becoming a fifth copy?
6. **Locks:** one system-wide publish lock today. If locks become per mailbox, what is the lock order, and how does
   wake cover takes as well as arrivals?
7. **Liveness when a mailbox refills from several writers.** Weak fairness doesn't help a delivery that is only on and
   off, and strong fairness is refused across actors. Should such a system be refused, reported, or does it need a
   new rule?
8. **What the gate can't express yet:** generic holders with links and outputs, the Driver's inbox as a
   `Mailbox<Message>` (needs `_Input: TLAKey`), and a judged gate record for slot holders.
9. **What gets deleted:** for each of the four copies above, what goes, and in what order after the switch.

## What we'd like back

- **A design doc** with the smallest types and step signatures.
  - For each of the four copies: whether it is deleted, derived, or kept as an independent check.
  - Your answer to each open item.
  - How each counterexample above comes out, by hand: states, edges and findings.
- **The decisions only the owner can make,** listed separately, each with a recommendation.
- **No code and no builds.** Put it on a branch beside this brief, as before.

Context: `answers-to-codex.md` answers 2, 5, 7, 11, 14 and 15; `composed-runtime.md`; `ready-turn-rule.md`;
`stuck-mailbox.md`; `soundness-reviews.md`.
