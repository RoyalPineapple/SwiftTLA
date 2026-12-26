# Answers to the receiving agent's questions (26 Dec 2026)

Written for whoever carries on from `HANDOFF.md`. It goes beyond the handoff notes. Every claim carries a label:
- **[measured]**: someone ran it, and the number comes from that run (the note it comes from is named).
- **[code]**: read in the source at the named branch and head on 26 Dec.
- **[decided]**: the owner decided it.
- **[not decided]**: nobody has decided it yet.
- **[opinion]**: the writer's own judgement. Weigh it as one view.

Branches read: `main` @ `83bd5c29`, PR 717's `claude/project-thread-o53tkt-merge2` @ `0ea57671`, and
`claude/composed-checker` @ `838c700f`.

The direct answers, one line each:
1. **Reduction:** linked reduction is deleted because it never paid off and no shipped model reaches it. Nothing replaces it yet. After the switch `#check` would have no reduction at all, which doesn't fit the owner's goal. This needs a decision (see 1d).
2. **One execution path:** yes for the author's own logic, which already runs the same struct methods in the check and in the app. No for the rules of composition (mailboxes, room, scheduling), which are still written four times.
3. **Trust:** the gate's reading of Swift feeds both `#check` and the TLA+ export. So where the gate is wrong, the two can agree on a wrong answer. The composer and the outer edges are still hand-written.
4. **Compiler:** the macro still runs the old compiler pipeline beside the gate. Swift macros force two scopes of one reader, not two readers. The rest is unfinished consolidation.
5. **Exceptions:** most are left over from the migration. The deeper pattern is that owned members, linked members and copies are separate code paths. One recursive member abstraction would remove whole classes of special cases.
6. **Speed:** no fundamental ceiling has been found per step. Realistic compositions are limited by the number of states, not by the cost of a step, and the composed Checker has no tool against that yet.
7. **Hindsight:** see section 7.
8. **The biggest worry:** the check and the running app disagree about how composed models talk to each other.

---

## 1. What happened to linked reduction?

**a. What it was, and what it did.**
- Linked reduction is about 2,000 hand-written lines in `Sources/SwiftTLA/Checker/Linked*.swift` and
  `ReductionIdentity.swift`, plus the engine model `LinkedPartition` [code, main]. It reduces only checks that run on
  the old `SystemMachine` with linked members.
- On main, a `#check` reaches it only when all four of these hold [code, main, via `cleanup/final-cut.md` section C]:
  - Value swaps have not already answered.
  - The claims are only invariants or reachability, with no view, symmetry, fairness group or freeze
    (`LinkedDiscovery.swift`, `concreteReason`).
  - The check runs at the default limit.
  - The member has no `@Process` (`LinkedTopology.swift`).
- Every deli chapter fails at least one of these. So **no shipped model is reduced by it** [code]. Deleting it costs zero
  states and zero seconds on every model we ship. Only its own 15 test files use it.

**b. Did we find a fundamental problem? Yes, two, both measured.**
- **Leaf-first costs more than the whole.** A leaf checked on its own must accept any input at any time, because it
  doesn't know what its parent will send. The deli's kitchen alone took 315,561 states, against 314,482 for the whole
  deli [measured, Ch3 deli, 23 Dec].
  - Checking by pieces hit the same wall when the member side faced "any sender": BankVault 11,200 states against 898
    for the full check; ParkingLot 22,400 against 376; LibraryDesk 38,872 against 284 [measured,
    `split-check/COST.md`].
- **Merging equivalent member states gains nothing on real models.** Strong merging gave no gain on the deli, because
  the kitchen's state shows through its later outputs (the bag carries the item). Ignoring private steps (branching
  bisimulation) gave about 40% [measured, Python sketch, 23 Dec].
- So the original plan was right that reduction belongs at the walls between models, and wrong about the environment.
  A leaf needs its parent's real behaviour, not "anything".

**c. The fix exists on paper.** The leaf's environment should be a *generated stand-in of the holder*: the holder minus
every field that can't affect what it sends the member (`split-check/COST.md`).
- The costs then add instead of multiplying. In a hand count of a teller and a vault, the full check is 4(K+1)(N+1)
  states; the split is 5(N+1) + 4(K+1) [hand-derived].
- Splitting wins only when both sides drop something; otherwise the check runs in full and says why.
- The soundness argument [`soundness/ARGUMENT.md`, attacked by an independent thread]:
  - For safety, the split is one-way assume-guarantee, which is sound if two premises hold: the stand-in covers the
    real member, and the environment covers the real sender.
  - The first version of the liveness argument was circular (6 counterexamples). The repair is proving obligations in
    rounds, one per step.
  - Stuck mailboxes, stops, refusals and claims about `isIdle` are never decided by pieces.
- The prototype (draft PR 630, `Prototypes/SplitCheck/`) decided 72 of 296 claim rows by pieces with 0 mismatches
  against the full check [measured]. It was paused because it walks `SystemMachine`. `split-check/HANDOVER.md` lists
  the five things the composed Checker must offer before it can be rebuilt.

**d. The honest gap.**
- The owner lists reduction as a core job of the product [decided, 24 Dec] and chose checking by pieces as the main
  direction for composed systems ("lean into check 2") [decided, 23 Dec].
- But the composed Checker has **no reduction of any kind** today [code, `claude/composed-checker`]:
  - Its handoff lists views, freeze and symmetry as reachable only through `MachineSide`, the scaffolding that gets
    deleted.
  - `CompositionSide` has no symmetry.
  - Value swaps (`Sources/Testing/SwappedCheck.swift`, PR 578) are wired only to today's checker.
- So **when `#check` switches, it loses value swaps too.** On the deli at 2 fillings, swaps halved the count (197,056
  against 393,992 states) [measured, PR 578].
- Nobody owns porting swaps or rebuilding checking by pieces on the new Checker [not decided]. **The deletion plan and
  the core-job goal don't fit together yet.** The owner needs to decide whether value swaps must work on the composed
  Checker before the switch. My recommendation is yes. Swaps are small and the gate already proves them; going without
  them would double some real checks.

**e. How the new checker is meant to handle state explosion.** In order of readiness:
1. Value swaps (ported; not owned).
2. Fingerprints for states and views, already the default for views [decided, 24 Dec].
3. Disk spill for the queue. It was built for today's checker (draft PR 671: 45 to 187 bytes per waiting state, exact
   on 5 proof cases [measured]) and parked so it can move to the composed Checker.
4. Checking by pieces with a generated holder stand-in (design and soundness argument only).
5. Random runs, `#check(Deli.self, random: .runs(...))`, reported as probabilistic [decided, spelling 24 Dec;
   prototype only].
6. Partial order reduction: 35 to 59% saved at 2 fillings on the deli, safety only, nothing for fair "eventually"
   claims [measured, Python twin]. Not planned.

---

## 2. Are we genuinely converging on one execution path?

**a. Which pieces survive** [code for what exists; decided where noted; opinion where marked]:

| Piece | Where (merge2 / composed-checker) | Fate |
|---|---|---|
| `_LinkedModel` | Runtime/Links/LinkedModel.swift, 109 lines | **Survives**: the one model protocol the runtime reads (`_turns`, `_take`, `_apply`, outgoing messages). `_Said` is due to be renamed `_Outgoing` [decided]. |
| `_LinkedComposable` | Checker/Links/LinkedComposable.swift, 895 lines | **Survives, separately**: what only the checker reads (key, formal value, names, claims, fairness, wiring). It has to stay a separate protocol because the checker imports the runtime and never the reverse [decided]. |
| `_OwnedHolding` | Runtime/Links/OwnedHolding.swift, 392 lines | **Deleted.** It is the slow path that still builds the system machine for owned holders. Direct emission replaces it, kind by kind [decided: no slow path]. |
| `SystemMachine` (+Checking, +Trace, SystemMembers) | Checker/, about 1,500 lines | **Deleted** in merge 2 or 3 [decided]. |
| `MachineSide` | Checker/ComposedMachineSide.swift, 253 lines | **Deleted** once views, freeze, refinement and several starts are on `CompositionSide`. It is scaffolding [decided]. |
| `CompositionSide` | Checker/Links/CompositionSide.swift, 136 lines | **Survives**: how the Checker sees a model. |
| `LinkedComposition` (the composer) | Checker/Links/LinkedComposition.swift, 594 lines | **Survives for now.** In the approved runtime design the composer shrinks to "a product of Drivers". That step is not built, owned or scheduled [opinion: it is the most important unscheduled step, see 2c]. |
| `Driver<Model>` | `claude/project-thread-zkwr8r-driver-reply`, no PR | **Survives**: the runtime, one per actor [decided, design approved 24 Dec]. |
| `LinkedActor`, `Mailbox`, `LinkCopies` | Runtime/Links/ | Today's actor edge. They become the Driver's edge (lock, publish, wake, stop) [opinion: `LinkCopies` should fold into the Driver; copies need no separate runtime]. |
| `MachineActor` | Runtime/ | Its public API stays. Its internals move to `_take`/`_apply` [agreed by the merge owner, 25 Dec]. |

**b. The smallest possible runtime** [approved design, 24 Dec]:
- **Per actor, one `Driver<Model>`:** the author's struct as an `@Owned` member, an inbox `Mailbox<Model._Input>`, and a
  scheduler service (`any TurnOrder`, `next(of: ready) -> Int`).
- **Two steps:**
  - `turn()`: the scheduler picks a ready turn, and the turn runs after there is room for what it sends.
  - `message()`: the receiver checks for refusal before taking the message, and needs room for what the delivery
    sends.
- **The edge** is all that stays ordinary Swift: the actor, one lock held from the room read to the last put, an atomic
  publish of everything a step sends, wake (mark asleep, then recheck), and stop (halts every actor).
- **The model supplies only** its input and output types, its step function, which steps can run now, its state as a
  value, and its claims [decided: "the model should basically just sit in it with limited generated extras"].

**c. Will checking and the app call the same transition?**
- **The author's logic: yes, already.** Both the composer and `LinkedActor` call the author's own methods through the
  generated `_take`/`_apply`, in place on the author's struct. There is no second state type (merge 1, PR 704) [code].
- **The rules of composition: no.** Delivery, room, idle guards, scheduling and copies are written four times
  [code]:
  1. The TLA+ export (`GateCore/ModelReader.swift`).
  2. `SystemMachine` (deleted at the switch).
  3. `LinkedComposition` (the check).
  4. `LinkedActor`, `Mailbox` and `LinkCopies` (the app).
- Almost every BLOCK in `soundness-reviews.md` since 23 Dec sits in the gaps between those copies. Examples: room
  inside `_takes` for copies but not for links; the busy rule counting a holder's own turns in the check but not in
  the app (OwnTick, a wrong "held"); sends published one lock at a time (PR 595).
- The Driver removes the app's separate implementation. The composer only becomes the same code when it is the
  generated product of Drivers [design item R3, not built].

**d. The final architecture** [opinion on the boxes' borders; the parts and the import direction are decided]:

```
            author writes                       @TLAModel struct Deli { state; actions; process; claims; @Linked/@Owned members }
                 │
     ┌───────────┴─────────────────────────┐
     ▼                                     ▼
  macro (one declaration)            gate plugin (whole module)
  thin emitter over the gate's       the ONE reader: refuses, resolves, writes the
  reading of this declaration        gate record (send counts, symmetry proof,
  → _LinkedModel + _LinkedComposable fairness, judged) + TLA+ export (.tla/.cfg)
     │                                     │                        │
     ▼                                     ▼                        ▼
┌─────────────── SwiftTLA (runtime) ──────────────┐          TLC (independent)
│ Driver<Model> = model + Mailbox + scheduler      │
│ edge: actor, lock, atomic publish, wake, stop    │◄── apps run this
│ Refusal (one typed error)                        │
└──────────────────────┬───────────────────────────┘
                       │ imported by (never the reverse)
┌──────────────────────▼───────────── SwiftTLAChecker ────────────┐
│ composition = product of Drivers (generated, R3)                 │
│ CompositionSide → ComposedCheck (thin outer loop)                │
│ Checker model: Explore · PathSearch · Replay · TemporalCheck     │◄── #check runs this
│ reduction: swaps · by pieces (stand-ins) · random runs · spill   │
└──────────────────────────────────────────────────────────────────┘
```

Gone: `SystemMachine`, `MachineSide`, `_OwnedHolding`, the generated `Machine` surface, today's checker loops, linked
reduction, the compiler's second reader, and the KnownGateGaps stand-ins.

---

## 3. What have we learned about the trust boundary?

**a. What we must trust in the finished system** [opinion, grounded in code]:
1. **The Swift compiler and the macro expansion.** They are the code that runs.
2. **The gate's reading of authored Swift**, for every fact `#check` takes from it instead of running the author's
   code: the identity and symmetry proofs (value swaps), how many messages each step sends (`_mostSends`), fairness
   marks (`SwiftBackend.linkedFairness`), refusals, and `#when` texts.
3. **The composition semantics**: today the hand-written `LinkedComposition` and the runtime edge.
4. **The Checker's outer edge** (`ComposedCheck.swift`, 318 lines) and the report and trace rendering.
5. **The engine generator.** The engine is generated by the version before it and checked in. CI checks that it
   regenerates unchanged (a fixed point). A generator bug that survives the fixed point is in the engine *and* in
   the engine's self-check, because both run generated code.
6. **TLC** as the independent second opinion.

**b. What stays hand-written** [code, composed-checker and merge2]:
- The checker's outer edge: `ComposedCheck` 318, `CompositionSide` 136, `LinkedComposition` 594, and the library side
  of `LinkedComposable` 895 lines.
- The runtime edge: `LinkedActor` 558, `Mailbox` 367, `LinkCopies` 269 and `LinkLocks` 100 lines.
- The gate (`GateCore`, 16.9k lines) and the export (`TLAExport`, 5.2k lines).
- The compiler (38.4k lines). The owner chose to keep it ordinary Swift for now [decided, 25 Dec].
- Reports (`Sources/Testing`).

**c. How much of the Checker is checked, by itself and by TLC** [measured, `composed-checker.md`]:
- **By itself:** the whole Checker on every graph up to 2 states. That is 4,096 inputs and 94,992 states with 0
  failures, and it found one real bug (undecided at full budget). The target of 3 states has not been run.
  - It leaves out parallel edges, action names, views, freezes, constraints and temporal claims.
  - Temporal claims are covered separately: 300 random graphs × 4 claims = 1,200 of 1,200 the same as TLC.
- **By TLC, the whole Checker: not yet.** TLC stalls after about 160 states, because the harness's `answer` step
  exports as a 1.7 MB expression (5,521 nested LET writes). That is an export-size problem with no owner.
  - Single engine models (Scheduler, for example) have TLC tests.
- **Side by side with today's checker:** 360 scenarios on the ports, and in none of them is the composed side wrong.

**d. Where SwiftTLA and the exporter could agree on a wrong result** [code + measured]:
- **Both read the gate.** The export *is* the gate's reading. `#check` runs the author's real Swift, but takes send
  counts, fairness marks and symmetry proofs from the same reading.
  - If the gate misreads a send count, both reserve the wrong room.
  - If it misreads a fairness mark, both judge liveness under the wrong fairness.
- **Both follow the same English rulings.** The room-first rule, the idle guard and the driven-member rule were each
  decided once in prose and then built into both. A wrong ruling shows up in both, so the comparison can't catch it.
  - **The live example:** circular full mailboxes. `#check` says held on C_Circ, G_Once and G_PingT. TLC passes
    C_Circ and G_LOnce too, because neither side defines "stuck". The app hangs in 29 of 30 seeded runs [measured].
    The fix (`NoStuckMailbox`, `stuck-mailbox.md`) is ruled, but its PR 716 is blocked.
- **Both use the same finite domains** (`@In` sizes, mailbox capacities). A "held" that is true only at the checked
  sizes looks equally good on both sides.
- **The golden graphs for the 195 shapes were recorded from TLC.** That is right for checking `#check`, but it makes TLC
  the oracle: where the export is wrong, the golden graph is wrong too.
  - Owned-copy graphs were re-recorded after the export's idle guard changed.
  - The only defence is hand counts and small twins written from the authored Swift's meaning, as the break-test
    method does. Keep doing that.

---

## 4. Why is the compiler still reading things twice?

**a. What is read twice** [code, merge2]:
- The macro (`Sources/ModelExpansion/ModelExpansion.swift`) calls `Gate.check(declaration:)`.
- It *also* calls `ModelSourceCompiler.parseForExpansion`, which runs the old pipeline in `Sources/Compiler`: Frontend
  `ModelParser*` 11.8k, TypeCheck 2.9k, Desugar 2.1k, Lower 2.7k, IR 4.6k, Driver 2.2k, and Backends/Swift 11.3k
  lines. That pipeline produces `MacroCompilation`, which `SwiftBackend` emits from.
- So both GateCore and the old IR decide what a model means. Several of the decisions that matter for soundness (send
  counts, fairness) were moved to read the gate. The Swift emission still comes from the IR.

**b. Swift macro limits versus unfinished work.**
- **A real limit:** a macro sees one declaration, with no type information. It can't see extensions, other files or a
  member's declaration. That forces **two scopes of one reader**:
  - Macro time: one declaration.
  - Plugin time: the whole module. It writes the record that `#check` reads (`_mostSends_<module>`, the symmetry proof
    `_symmetry_<module>`, `_judged_`).
  - Holders read their own marks from `Gate.check(own.view)` for exactly this reason.
  - The KnownGateGaps stand-ins exist only because some test targets don't run the plugin.
- **Unfinished consolidation:** the limit does *not* force two readers.
  - The IR pipeline still exists because the emitter writes the generated `Machine` surface: about 19,800 generated
    lines that today's checker reads.
  - It dies with today's checker. The one-gate design (20 Dec, PRs 2 to 5) planned this: the macro calls the gate,
    `AuthoringRestrictions` is deleted, the glue writer works from the gate's `Model`, and the Compiler front, middle
    and Swift backend are deleted.
  - Step 1 (PR 547) landed. Steps 2 to 5 waited on the runtime switch.

**c. With one week on compiler architecture** [opinion; the order is the owner's, 25 Dec]:
1. Delete `Compiler/Frontend`, `TypeCheck`, `Desugar`, `Lower`, `IR`, `Specialize` and `Link`: about 27k lines.
   - This can only start once `#check` is on the composed Checker, because the generated `Machine` surface is its last
     consumer.
   - Rewrite the Swift emitter as a small backend over `CheckedModel.Model` that writes only the protocol
     conformances, the input list, claims and fairness.
2. Move KnownGateGaps holders into a plugin target. Then delete `standInMostSends`, `_noStandInCount` and
   `_knownGateGaps_`.
3. Count sends where the reader writes them (`LinkedDelivery.enqueue`, the member `.send` route, `Held.write`), not by
   matching expression shapes afterwards. Then delete `throughCopies`.
4. Name the passes in the usual order (parse, resolve names, check types, lower, emit) inside GateCore. Have a fresh
   reader explain the compiler back from the source alone.

---

## 5. Are we accumulating exceptions to our language rules?

**a. Temporary, from the migration** [code, `merge2-fixes.md`]:
- **Stand-in send counts and KnownGateGaps:** only for test targets without the gate plugin. A user model never
  reaches them, which the review confirmed. They are deleted when those test holders move to a plugin target.
- **OS_Desk and OS_Hall** (a process turn that calls an owned member with outputs): the composer finds 1 state where
  TLC finds the whole graph. It must be handled, or refused by name.
- **The 10 shapes the composer can't read** (models that await, or that both say and send), the 13 AW shapes still on
  the old search, and the 15 owned-copy shapes waiting for `holdsOnlyLinked` to accept owned copies.
- **Fairness left undecided** for `@Fairness` groups, `on:` projections, families, unevenly marked processes and
  copies that hold members. These say undecided and are never wrong.
- **The scheduler.** It has no special rule of its own. It is a `@Service` whose reply is drawn from an argument (gap
  8, widened). The real special rule is `Gate.drivenMembers`: a member that the holder runs with `model.run(turn)` has
  no turns of its own. That rule is general, kept in one place, and was ruled to match actors [decided].

**b. Real limits of the language** [opinion]:
- **Macro scope:** module facts need the plugin. That stays.
- **Bounded domains:** every result is relative to `@In` sizes and capacities. That stays and must be reported (see 8).
- **Refusal after a write is a compile error.** That is a deliberate rule, not a gap [decided].

**c. Reader gaps that are not fundamental:**
- The gate refuses `??`, `removeAll`, nested enum patterns in `case`, and an early `return` in handlers.
- A gate-checked model can't call another model's statics.
- These hurt the engine models every day (see question 9 when it is answered).

**d. Are we solving shapes one at a time? Partly, yes** [opinion].
- The 195-shape catalog is a good test grid. But the fixes have often been per kind of member:
  - Copies have their own runtime (`LinkCopies`), numbering (`LinkedCopyNumbering`), room rule (in `_takes`) and
    send counting (`throughCopies`).
  - Owned holders have `_OwnedHolding` and `linkedHolderSource`.
  - Linked members have `LinkedActor`.
- The abstraction that would remove whole categories is **one recursive member**: every member is a `Driver`, a holder
  is itself a `_LinkedModel`, and copies are a dictionary of Drivers. Owned, linked and copies would then differ only
  in *who delivers and when* (the holder in its step, or a mailbox at any time), which is a scheduling parameter.
- The runtime design points there. The checker side hasn't been pulled along.

---

## 6. What is the performance ceiling?

**a. No fundamental reason found.** A macro-generated generic step ran at 8.6 ns, against 7.4 ns written by hand and
10.4 ns through an existential [measured, generics spike, 24 Dec]. Every gap found so far was a fixable emitter or
library cost.

**b. What dominates now** [measured, ComposedGrid, release, callgrind; `composed-checker.md` and
`temporal-claims-and-speed.md`]:
- Composed: **2.86e9** instructions. Today's checker: **2.35e9**. About 1.2×.
  - It was 4.75e9 before the edge work, 4.22e9 after it, and 3.19e9 after the copy fix.
- The rest sits mostly in the generated engine steps: Checker `_apply` 29% and `_take` 22% inclusive.
- Known causes still in it:
  - `_OwnedTurn` holds `inner: [_OwnedTurn]`, so every turn copy retains. That was 17% at an earlier profile. The fix
    is a small trivial turn value, which needs a runtime type change.
  - `AnyHashable` state and input keys in the composer (`_LinkedComposable._linkedKey: AnyHashable`,
    `LinkedComposition`). A typed `[Snapshot: Int]` seen table has replaced one of these, for runs without a view.

**c. Could the compiler remove it for every model? Yes, and that is where the wins came from.**
- The 4.22e9 → 3.19e9 fix moved the admit check before the in-place closure in the *emitter*, so every user model
  with members gets it.
- The same holds for a trivial `_OwnedTurn` and for typed keys or 64-bit fingerprints in place of `AnyHashable`
  [opinion: do these in the emitter and library, never per model].

**d. Realistically large compositions: the number of states is the problem, not the cost of a step**
[measured, deli study]:
- The Ch3 deli at 1 filling is 1.06M states; at 2 fillings, 106.8M (53.4M with swaps).
- Today's checker on the deli: 2 fillings, 262,405 states (the same as TLC) in 792 s against TLC's 66 s. On that
  version, SystemMachine bookkeeping took 70% of the time.
- The composed Checker is single-core, keeps its queue in memory, and has no reduction (see 1d).
- So on a realistic composition it runs out of memory before speed matters. The order that would help: swaps, spill,
  pieces, then random runs labeled as probabilistic. Parallel search was parked [decided, 22 Dec: "parallelism isnt
  that interesting"].

---

## 7. What would we change if we started again? [opinion throughout]

**What turned out well:**
- **The author's struct is the state** (merge 1). It removed a whole generated type and its conversions, and made "the
  machine you check is the machine you run" true for the author's own code.
- **Comparing every shape with TLC, and independent break-test reviews.** The reviews found many wrong "held" results
  that tests written by the builders had passed. Examples: identity from an extension, the busy rule (OwnTick), the
  refinement constraint (12 wrong held), and sends published one at a time.
- **Checks before writes as a compile error,** in place of undo. It deleted a whole runtime mechanism and made the
  in-place step simple.
- **One typed `Refusal`:** 52 instructions per refusal and no allocation, against 377 for plain throws [measured].
- **Generated engine at a fixed point,** checked in. It is a sound bootstrap and keeps the engine reviewable.

**Regrets:**
- **No single executable definition of composition.** The rules were decided in prose and built four times (export,
  `SystemMachine`, composer, actors). Most review BLOCKs live in the gaps between those copies. In hindsight the first
  thing to write was one small SwiftTLA model of the semantics (the Driver and its product), checked by TLC. Every
  other copy would then be generated from it or tested against it.
- **Building linked reduction and checking by pieces on `SystemMachine`** before the composer existed. About 2,000
  lines plus a paused prototype now have to be rebuilt.
- **Keeping the old compiler pipeline next to the gate** for a week after the gate was decided. Every soundness fact had
  to be moved across by hand, and some stayed on the old side (send counts) until reviews caught them.
- **Many parallel threads on stacked shared branches.** Merges took longer than features. Finished work waited behind
  unrelated work: merge 2 has been "nearly green" for more than a day.

**What to delete beyond the plan:**
- `LinkCopies` and `LinkedCopyNumbering` as separate paths, once copies are a dictionary of Drivers.
- `FairGroupSearch` (no product user).
- `_applyBeyondCheckedSizes` as soon as the Checker no longer needs it.
- Every special case that exists for a test target without the plugin.

**Where we fight our own architecture:**
- **The engine bootstrap.** Every library change rebuilds the engine models (10 to 15 min), and a regeneration takes
  about 20 min. Renaming a library symbol needs a hand bootstrap. That makes the engine the slowest code to change,
  when it should be the easiest.
- **The gate's refusals in engine models:** `??`, `removeAll`, early `return` and nested patterns. Engine code bends
  around them.
- **Macro scope against module facts**, which forces records, stand-ins and holders reading their own view.

**The most important thing the handoff doesn't say:** our biggest source of wrong "held" results has been *two
implementations of one rule*, not bugs inside one implementation. Before building anything that crosses a model
boundary, write the rule once as a model and derive the rest from it.

---

## 8. What are we genuinely worried about?

**The most likely cause** [opinion]: the check and the app disagree about how composed models talk to each other.
- In concrete terms: a mailbox, room or scheduling rule that `#check` and TLC both apply, while the actors the developer
  ships do something slightly different. Or a rule that all three apply, but that doesn't match the developer's
  picture of Swift actors.
- Why:
  - That code is hand-written in several places (see 2c).
  - TLC compares only the check with the export, never with the app.
  - The app-against-check test (record real runs and confirm each step against the check's graph) covers 10 linked
    shapes so far (`LinkedAppRunTests`).
  - It has already happened in reviews: sends published one lock at a time (PR 595); the busy rule (OwnTick, a wrong
    "held"); `#oneOf` in place leaving the check in 240 of 2,000 runs; and the circular room wait, where the check
    says held and the app hangs.
- The owner has said concurrency and actors should be a main reason to use the product [decided, 25 Dec]. That makes
  this the place a wrong "correct" would hurt most.

**Second most likely:** the gate accepts Swift whose meaning it misreads, and `#check` trusts a fact derived from that
reading.
- Examples: symmetry, identity, send counts, fairness.
- Five reviews blocked on this class: protocol-extension shadowing, `extension T: Hashable`, backticked
  `@_implements`, an `assert` in an extension, and bare-name allow-lists (PR 714).
- Each was closed with an allow-list patch, and the next review found another way through. A closed world built on
  allow-lists in an open-world language will keep leaking.

**Third:** results that are true only at the checked sizes, or true for the wrong reason, read as "correct" (see
question 10 when it is answered).

**What would reduce all three most** [opinion]:
1. Generate the composer and the runtime edge from one Driver model (2c).
2. Make the app-against-check replay part of `#check`'s own test suite for every shape, not 10.
3. For gate-derived facts, check the fact against the running Swift where that is cheap. For example, run `==` on
   swapped values during the check, and count actual sends against the gate's count.
