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
1. **Reduction:** linked reduction is deleted because it never paid off and no shipped model reaches it. Nothing replaces it yet. The owner has decided that value swaps must work on the composed Checker before `#check` switches (see 1d).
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
- **Decided (26 Dec):** value swaps must work on the composed Checker before `#check` switches. This is recorded in
  `composed-checker.md`. Nobody owns it yet, and nobody owns rebuilding checking by pieces on the new Checker. Until
  both have owners, the deletion plan and the core-job goal still don't fit together.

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

---

# Questions 9 to 14 (added 26 Dec, same labels)

The direct answers, one line each:
9. **SwiftUI for state machines:** for a single model, nearly. For composed engine code, not yet: the engine models
   bend around what the gate refuses.
10. **Useless specifications:** partly addressed. Reachability goals, the "no start" outcome and hints about steps
    that are never taken exist. Action coverage, vacuous implications and "true only at these sizes" are not
    reported, though the checker already has what it needs for most of them.
11. **Recursive composition:** no. A holder still has to know what kind of member it holds and how that member is
    built, and the composer flattens the tree into leaves.
12. **Progressive disclosure:** it works up to the first member. Adding a member, a process to a holder, or a fairness
    mark that should survive embedding all force restructuring today.
13. **Evidence outside the repo:** most counterexamples from the outside reviews exist only as notes. The table in
    section 13 lists which have tests.
14. **The ideal SwiftTLA:** see section 14 (opinion).

---

## 9. Have we achieved SwiftUI for state machines?

**Where it felt natural** [opinion, backed by the spec readings of 47 engine models and 25 ports/demos, 24 Dec,
`cleanup/spec-reading/patterns.md`]:
- **A struct with stored state, `@Action` methods and computed-Bool claims** (`@Invariant var x: Bool`). New users
  wrote checked models from the README alone. In the new-user trial of 23 Dec, all 15 of 15 checked a model and
  caught their planted bug [measured].
- **A loop written as a `@Process` with `@Step`s** in place of a phase enum. It reads like ordinary sequential Swift
  (ShortestTraceSearch, StronglyConnectedComponents, the deli kitchen).
- **Results as `@Outputs` cases with payloads, handled by `@Outputs(of:)` in the holder.** The composed Checker is
  built this way (`Checker` holds `Explore`, `PathSearch`, `Replay` and `TemporalCheck`) and it reads well.
- **`TotalMap`, `CaseIterable` enums as ids, and optionals or payload cases** in place of sentinel values.

**Where we wrote awkward code to satisfy the compiler** [code and dent list, `engine-composition/composed-checker-dents.md`]:
- **The gate refuses ordinary Swift:** `??`, `removeAll`, nested enum patterns in `case`, an early `return` in a
  handler, `.sorted()`, `ClosedRange.filter`, and Dictionary-typed state in places.
  - Engine code is rewritten around each one: if/else ladders in place of `guard ... return`, `filter` in place of
    `removeAll`.
  - New users hit the same wall ("common Swift (guard / if case / for / optional) refused with a generic message",
    new-user trial).
- **Questions and answers forwarded by hand:** about half of `Checker.swift` forwarded `Explore`'s questions out and
  the answers back in (nine actions). That was before services answered inside a step (gap 8).
- **Stand-in `@In` domains on actions only the holder calls**, and an identity domain of `0...3` that the run doesn't
  enforce.
- **Ordering rules about writes:** a refusal after a write is a compile error, which forced reorderings across member
  calls (ArrivalReview).
- **Hand-written `var pc` loops in 11 of 39 engine models** (count of 21 Dec), against the rule "no hand written things
  when we have a feature for it".
- **Rules around members:** a gate-checked model can't call another model's statics, and member output types can't be
  state.
- **Build time.** Every library change rebuilds the engine models (10 to 15 min), and regeneration takes about
  20 min. That makes writing SwiftTLA in SwiftTLA the slowest loop in the repo.

**The language improvements that would have helped most, in order** [opinion]:
1. Accept the common control-flow Swift: `guard`/early `return`, `??`, `if case`, `for` over finite collections, and
   `removeAll(where:)`. Each has a direct TLA+ reading, so this is reader work, not new semantics.
2. A synchronous service answered inside the step (gap 8). It is now partly built.
3. Member actions called only by the holder need no `@In` (gap 3, built).
4. Incremental engine regeneration, one model at a time instead of the whole engine.
5. Errors that name the refused construct and its accepted spelling, not a generic refusal.

**Verdict** [opinion]: SwiftUI for *single* state machines, yes. For *composed* ones, not yet. The test is whether a
new engine model reads like idiomatic Swift without knowing the gate's list, and today it doesn't.

---

## 10. Can we tell a correct specification from a useless one?

**What exists** [code, main]:
- **`@Reachable` claims** report `held` / `notReached` with a witness trace (`CheckReport.witnesses`). This is the
  main tool against vacuous success, but only when the author writes one.
  - Bug hunt, item A2: an owned member waiting at `.pending` froze its holder, `#check` said "held", and only the
    declared reachables came back "not reached" [measured, `bughunt/RANKED-BUGS.md`].
- **No starts:** when an `@Assumption` excludes every start, the run reports it (`ExplorationControl.noInitialStates`)
  and doesn't pass vacuously.
- **Hints in traces:** for a failed liveness claim, the trace lists steps that stay possible (or are possible again
  and again) on the repeating part but are never taken, and suggests `@Fair` (`UntakenCycleActions`).
- **What the check assumed:** `claimsLeftOut`, `constraintsApplied`, `fairnessAssumed`, `bounds` (copies at once),
  `reachedLimit`, `states`, `depth`, and fingerprint odds under a view.
- **Built-in claims:** deadlock (a stop with a process not finished), `NoUnacceptedMessage`, and the idle/settle
  claim. `NoStuckMailbox` is ruled but blocked (PR 716).
- **`#check(failing:)`** for models meant to fail. It names the claim that must break.

**What is missing, though the checker already has the information** [opinion, on what the code holds]:
1. **Action coverage:** which actions, process steps and output handlers never fired, and which were never even
   enabled. The checker has every labelled edge, so this costs one pass over the edges. It is the cheapest and
   strongest signal of "this specification doesn't do what you think".
2. **Vacuous implications:** an invariant `a ? b : true` or `!a || b` whose `a` is never true. The gate sees the
   claim's shape, so it could mark the antecedent, and the checker could count states where it holds.
3. **How much the constraints cut:** how many states and edges each `@Constraint` / `@ActionConstraint` turned away.
   The fingerprints of turned-away states are already kept (PR 646).
4. **Sizes as part of the verdict:** "held for 2 fillings and capacity 1" in the headline, taken from `@In` domains
   and capacities. Today the sizes are scattered or implicit.
5. **Claims that can't fail:** the spec readers found claims that restate an action's guard. A mutation pass (drop
   each guard, and see whether any claim notices) would find specifications that pass for the wrong reason. This is
   the most expensive item; offer it as an opt-in.

Liveness specifications that pass only because fairness was assumed are covered by `fairnessAssumed`. Nothing says
*which* fairness condition the verdict depended on.

---

## 11. Is composition genuinely recursive?

**No** [code, merge2 and composed-checker; `composed-checker.md`]. A holder still needs to know what it holds:
- **Fairness depends on the kind of member:** `_ownedMemberFairness` has overloads for a single model (by turn number),
  a nested holder (by wrapped turn, or by number in `_fixedTurns`), and copies (each copy apart).
  - Copies that hold members of their own get `nil`, which means undecided.
  - A member's own `@Fair` and input marks promise nothing inside a holder. That mirrors the export, so it is
    consistent, but a model's fairness doesn't survive being embedded.
- **Send counts:** an owned member's count needs that member's link table. A stand-in cell that needs one stops
  (`_noStandInCount`). Room checks for an owned member's own turn are missing (QHost: 5 states against TLC's 4).
- **The composer flattens the tree:** `LinkedComposition` builds one product over the leaves. Holders don't compose
  their members' compositions.
- **Kind checks:** `holdsOnlyLinked` refuses owned copies today (15 shapes).
- **Shapes not yet handled:** 10 shapes the composer can't read (await, or both say and send). OS_Desk and OS_Hall
  find 1 state where TLC finds the graph. T_OC_PLA and WO_OC_PLA lose states (110 against 169).
- **Holders read only their own part:** they get their marks from `Gate.check(own.view)`, because the macro can't
  read a holder whole.
- **Features refused in models with members:** `previous` checks, per-id temporal claims, and a `@Process` on a
  `@Linked` holder (with the wrong refusal message).
- **Generic slot holders** (Driver) are formalised as strings and have no judged gate record.

**Where it should end up** [opinion]: a member is described to its holder by a fixed interface: its inputs, its
outputs, what it may send on each link, whether it is quiet, and its fairness conditions as opaque labels.
- Every holder is itself a model with that interface, so the nesting depth never matters.
- The composer is then the product of Drivers, composed one level at a time.
- That is the same change as the "one recursive member" in answer 5d. Owned, linked and copies differ only in who
  delivers and when.

---

## 12. What happened to progressive disclosure?

**It works up to the first member** [opinion, grounded in the deli story and the new-user trial]:
- A struct with state and an `@Invariant` → actions → `@Reachable` → a `@Process` → `@Eventually` → `@Fair`. Each
  step only adds code.
- The deli chapters were written in exactly this order. The one deliberate rewrite in the story is turning `serve`
  from an `@Action` into a `@Process` step.

**Where it breaks today** [code and notes]:
1. **Adding the first member restructures the model:**
   - Field names change in traces and exports (`role.self.x` appears only once a model holds members; `split-check`
     HANDOVER item 2).
   - Claims that read members must be named by path (`Holder.lamp.neverLit`).
   - `previous` checks and per-id temporal claims stop being accepted.
2. **Adding a `@Process` to a `@Linked` holder** is refused, and the message names the wrong cause.
3. **Fairness doesn't carry into a holder.** A model that held its `@Eventually` alone needs new marks once it is
   embedded (see 11).
4. **Types from another file:** state types must be nested and `CaseIterable`. A holder whose member uses a type from
   another file needs the gate plugin ("The macro cannot judge this model alone"). That is a build-setup step, not a
   code step, and nothing tells a new user.
5. **Ordinary Swift refused** (see 9). A user's existing helper often has to be rewritten the first time it enters a
   model.
6. **`#anyOf` in an init** traps when the model runs outside a check (`ModelRun` needs `starts { }`).

The fix that matters most is 1: a model's fields and claim names should not change when it gains a member
[opinion].

---

## 13. What evidence exists outside the repository?

**Update, 26 Dec:** the evidence is now in a private support repo, `RoyalPineapple/SwiftTLA-support` (main at
`0362ff35`). It copies the project folder with the same paths, so references such as
`soundness/review-704/REPORT.md` work as written.
- Its `README.md` lists every folder and the findings that matter most.
- `FINDINGS-FROM-PROJECT-NOTES.md` writes up the findings that existed only in notes.
- Left out: the TLC jar, build output, TLC state dumps, screenshots and three raw outputs over 10 MB. Their summary
  reports are kept.

Most of it is in the project folder, not the repo. The owner is setting up a private support repo for it [decided,
26 Dec]; the thread doing that will publish the file list. Folder sizes on 26 Dec [measured]:
- `soundness/`, 165 MB: the argument, attack folders, and more than 60 review reports with cases and TLC output.
- `engine-composition/`, 15 MB: the dent list, self-check harness, TLC wrapper and speed profiles.
- `composition-graphs/`, 13 MB: TLC graphs for the shapes.
- `cleanup/`, 1.4 MB.
- `new-user-trial-2026-12-23/`, 1.2 MB.
- `bughunt/`, 312 KB: 96 differential models, tools, triage, and the ranked bug list.
- `checker-perf/` 148 KB, `fairness/` 96 KB (the random fairness harness), `reduction-study/` 56 KB (Python and C++
  twins of the deli), and `split-check/` 32 KB.

**Which named counterexamples have a test.** I grepped the repo by case name on 26 Dec. A case renamed inside a test
would not show up, so treat "notes only" as "not found by name".

| Case | What it shows | In the repo? |
|---|---|---|
| T_LC_Reopen, ShelfVisit | copy removed and reinserted in one step; request as pick | main |
| OwnTick (busy rule, wrong held), H8 (owned call's link sends), OS_Desk/OS_Hall (known issue), H_Poke/H_Ask (copies room), trapping init | | PR 717's branch only. They land with 717 |
| PlantedViewLabel, PlantedFirstFindingPastLimit, unfair-member twins, random fairness model | composed Checker temporal claims | `claude/composed-checker` only |
| DrivenBell / FadingBell | Driver = TLC (12 states) | driver branch only, no PR |
| Extension identity | `extension T: Hashable` gives custom identity | main has gate tests for extension marks (PR 714). The reviewer's exact cases weren't found by name |
| C_Circ, G_Once, G_PingT, G_LOnce, L_PingT, L_Drain, Q_Quiet | circular full mailboxes: held while the app hangs | **notes only** (`soundness/review-704/cases/`, `review-room-rule/`, `review-716/`) |
| QHost | room check for an owned member's turn (5 against 4) | **notes only** (`review-merge2/recheck-7b63/`) |
| U_Self, U_Shadow, K_Own, K_Port0 | send-count undercounts | **notes only** |
| GOwnHold, GHandler, GLinkHold | per-message receive guard (app leaves TLC's graph) | **notes only** |
| ViewLabel, ConstrainedRef, ActionConstrainedRef | violated from an unfair loop under a view; 12 wrong held under constraints | **notes only** (`review-681/`, `review-696/`) |
| PickTalkDesk | `#oneOf` in place leaves the check in 240 of 2,000 runs | **notes only** |
| WalkHall | a refused send after silent turns recurses | **notes only** |
| VShadow, the PR 679 and 689 cases | protocol-extension shadowing, `@_implements`, `assert` in an extension | **notes only** |
| The 96 bug-hunt models and their hand-written TLA+ twins | differential evidence | **notes only** (`bughunt/`) |
| The 33-case TLC catalog for checking by pieces, and the 296 claim rows | soundness of the split | draft PR 630 branch plus `soundness/round2-cost/` |

**What would be lost without the support repo** [opinion]: every wrong-"held" case found by an outside reviewer that
isn't in the table as landed. Those are the cheapest regression tests we have. Each of the "notes only" rows should
become a test in SwiftTLA when its fix lands: case, TLC graph and the expected verdict.

---

## 14. If time were unlimited: the ideal SwiftTLA [opinion throughout]

Grounded in the ten principles and in what the owner has said the product is: the Temporal Logic of Actions in Swift,
concurrency and actors as the main reason to use it, and SwiftTLA built in SwiftTLA.

**The language.**
- Ordinary Swift structs. The accepted subset is defined by meaning, not by a list of spellings: every construct
  with a total, finite TLA+ reading is accepted, and anything else is refused with the accepted alternative named.
- Actors are the unit of composition. A model is an actor's behaviour: inputs in, outputs out, its own process, and
  links to other actors.
- One kind of member, recursive. Whether a member is owned or linked is a delivery choice, not a different feature.
- Claims are computed Bools with marks. Sizes (`@In`, capacities, copies) are part of the declaration, so every verdict
  can name them.

**The compiler.**
- One reader, the gate, in two scopes: the declaration for the macro, the module for the plugin. Named passes: parse,
  resolve, check types, lower, emit.
- The emitter writes only what is specific to the model: the protocol conformance, the input list, claims and
  fairness labels. Everything else is library code.
- Every fact the checker takes from the reader is either cross-checked against running Swift or covered by a
  test that compares it with a hand count.

**The runtime.**
- `Driver<Model>`: model, mailbox and scheduler, plus a thin actor edge.
- The rules of composition exist once, as a SwiftTLA model that TLC checks. The app runs it, and the checker explores
  the product of it.
- "The app cannot do anything the checker can't" is tested on every shape by recording real runs and replaying them
  in the check.

**The checker.**
- A composed SwiftTLA model, checked by itself on every small graph and by TLC as a whole.
- The ladder, by what is known:
  1. Exhaustive.
  2. Exhaustive with proved symmetry.
  3. By pieces, with generated stand-ins and a checked argument.
  4. Bounded.
  5. Random, with its odds.
- The report always says which rung answered, at which sizes.
- It runs as fast as hand-written Swift, spills to disk, and resumes.

**The developer experience.**
- `#check` runs in ordinary `swift test`, fast enough to run on every save for small sizes.
- A failure is a Swift test failure at the authored line, with a trace you can run as an executable counterexample.
- Every report also says what you didn't test: actions never taken, claims that can't fail, sizes and assumptions.
- TLA+ export stays available as evidence that we agree with the standard, never as something the user has to read.

**What I'd refuse to ship without:** the single executable model of composition (answer 2), and action coverage in
every report (answer 10). Together they close the two ways a confident "held" goes wrong: the check and the app
disagreeing, and a specification that checks nothing.

---

## 15. Recursive Driver composition

Written 26 Dec. This is a design answer: no new builds or runs. Sources:
- The code at the Driver branch `claude/project-thread-zkwr8r-driver-reply` @ `e09d20d0b`, which carries the composer
  and the runtime too.
- The answers of the thread that built the Driver ("the Driver builder").
- One read of 15.1 and 15.3 by the outside soundness reviewer. Its five points are folded in.

Labels:
- **[code]**: read at e09d20d0b, with file:line.
- **[recommend]**: our design opinion.
- **[unknown]**: nobody has worked it out or pinned it with a test.

Where the Driver builder's notes and the code disagreed, the code wins. That case is marked.

### 15.1 Is the schedule legal? Yes. Most expectations are right; four need correcting

**Your system, as the composer would read it** [code]:
- **Two actors.** Store, Sales, Checkout and Warehouse are one actor: owned members are stepped inside their holder's
  value. Inventory and Stock are the other actor.
- **The linked Inventory has one inbox and one outbox, each with capacity one.** Capacity is per member and applies to
  both boxes (`LinkedComposition.swift:294`).
  - Both callers' requests share the inbox.
  - Inventory's outputs to Store and its *answers to awaited requests* share the outbox.
- **A request carries a return address.** It holds the caller node, the await site, and the copy id when there is one
  (`LinkedRequest`, `LinkedComposable.swift:833-857`).
  - The caller node is **Store**, the actor that holds the awaiting member: "the caller is the holder, whose value holds
    the member" (`LinkedComposable.swift:218-223`).
  - Checkout and Warehouse are told apart by their await site, not by their own node.
- **The export does the same.** It enqueues the reply on the answering member's outbox
  (`GateCore/ModelReader.swift:1647-1650`).

Walking the schedule:
1. **Inventory takes Checkout's `reserve`; the answer fills the outbox.** Legal.
   - Delivering a request reserves room for the handler's most sends *plus one* for the answer in the outbox
     (`LinkedComposable.swift:659-666`).
   - Port 0 is the outbox, which carries the handler's outputs to Store. `sends(_:)` takes the handler's static
     per-port counts, outputs included, and adds 1 to port 0, so the +1 sits on top of the outputs' most.
   - The outbox was empty, so the delivery runs. Stock goes from 1 to 0, and `answer(true) → Store@site(Checkout)` is
     in the outbox.
   - Warehouse's `remove` could only enter the inbox once `reserve` had left it, because the inbox capacity is one.
     So step 2's state is reachable.
2. **Warehouse's `remove` is at the front of the inbox. It is blocked, not refused.**
   - The delivery needs one slot in the outbox, which is full. Room is checked *before* the handler runs
     (`roomy`, `LinkedComposition.swift:382` and `:423-433`), so this is not a successor.
   - It is not a `NoUnacceptedMessage` finding either: only a delivery that has room *and* whose handler refuses is one
     (`refused`, `:388-391`).
   - Stock is untouched and the request stays queued. **Your expectation is right.**
3. **The answer to Checkout leaves the outbox.** This is the step `inventory.outputs` / reply, with the receiver Store.
   - Outbox deliveries reach a holder **even while it is busy** with an owned member's turn (`:371-373`; only inbox
     fronts wait for busy receivers). So an answer can't be held behind its own caller. That is what keeps this system
     free of a circular wait.
   - The answer step applies `._answer(reply, address)`, which moves the awaiting process past its await and **sends
     nothing** (`_sent = []`, `SwiftBackend+System.swift:1513-1521`).
   - Whatever Checkout does next, including any send, comes in a **later turn**. Your "resumes in a separate turn" is
     the current behaviour.
   - After step 3 the outbox is empty, and Warehouse's delivery is enabled.

**Corrections:**
- **(a) "Its handler would return false" doesn't decide anything.** Room is reserved for the handler's *static* most
  (the gate's per-link count, plus one for the answer) before the handler runs.
  - The reply value plays no part. A reply of `false` is still one reply.
  - If "return false" meant a `#when` that refuses, that is a different outcome: once room exists, it is a
    `NoUnacceptedMessage` finding, not a reply.
- **(b) "No scheduler credit for a blocked delivery":** right in effect, wrong in mechanism.
  - Deliveries are never scheduler picks. In the check there is no scheduler: every enabled step is explored. Fairness
    is one *weak* condition per mailbox, per copy id for copies, and a delivery takes the receiver's own mark
    (`LinkedFairnessCondition.delivery`).
  - A delivery without room is not enabled, so it is owed nothing.
  - In the Driver design the scheduler orders only the actor's own process turns. Deliveries are the Driver's separate
    `deliver` step.
- **(c) "Exactly one reply to each original caller":** right, with one nuance. The reply goes to Store plus a site,
  and Store's generated `_linkedAnswered` routes it to Checkout's or Warehouse's await.
  - If a caller is removed (a copy), its answer is marked retired and dropped (`retireCalls`, `:493-505`).
- **(d) "No extra interleaving introduced by Sales":** right while Sales has no process of its own.
  - Checkout's process turns are Store's turns, wrapped through Sales as `_OwnedTurn(box:turn:copy:inner:)`
    (`OwnedHolding.swift:155-171`). They have the same number of interleavings, with a longer label.
  - Every owned member's turn holds back the holder's *actions* (`_holdsActions` is `box >= 1`,
    `SwiftBackend+System.swift:1275-1277`).
  - A turn blocked at an await yields no outcome, so it should not make Store busy. That is an inference; it is not
    traced to the end [unknown].

**The Driver builder's note said there is no shared outbox, and that replies go to a per-site route that needs no
room.** That is wrong at e09d20d0b:
- The per-site *route* is the return address (`_linkedAwaitSites` → `LinkedCaller`).
- The *message* still travels through the answering member's outbox and takes room there.
- A design where replies bypass the outbox is possible, and arguably better: a caller blocked at a site has at most
  one call open there, so a reply slot per site never overflows. **That is a semantic change.** It must change the
  export and the composer together, and get an outside review. It is not current behaviour.

**What would make this schedule *unsafe* today** [code]:
- In the composer, sends made by **owned members** on links given to them are checked for room *after* the step, by
  the sends that actually happened (`sendsUncounted`, `LinkedComposition.swift:479-488`). Checkout's `reserve` is one
  of these.
- The export reserves the *static* most *before* the step.
- For a send that always happens, the two agree. For a conditional send they can disagree. That is the PR 716 class
  (Q_Quiet), already ruled: "#check and the app both reserve the gate's static count".
- The same class covers owned members' *own turns*.
  - An owned member's process turn whose holder's `@Outputs` handler may send gets no room check in `#check` today.
  - QHost: `#check` 5 states, TLC 4. Main has this too.
- In both cases Swift finds more states than TLC, so no safety claim is wrongly held. **It is not harmless:**
  stuck-mailbox and liveness answers can differ.
- Pin your case with a conditional send from Checkout to catch it.

**The app can't run this system yet** [code]:
- On this branch `LinkedActor` has no request/answer path. `LinkedRequest` exists only under `Checker/Links/`, and
  `LinkedActor.deliver` reserves `_sends(message)` with no +1 (`LinkedActor.swift:413-414`).
- A request kind was built on `claude/project-thread-zkwr8r-app-wiring` (`LinkRequests.swift`) for the linked shapes,
  where the answer also goes in the answering actor's outbox after the step's own sends.
- Owned members with links of their own are `appUnwired` there.

### 15.2 Where the decisions should live

Your split is right, with one change: **room is not a per-Driver decision.** No Driver can see another actor's
mailbox.

| Decision | Who sees it | Today [code] | Recommendation |
|---|---|---|---|
| Local guard (`#when`, picks, nested owned calls) | the actor's own model, through its owned tree | `_take`/`_apply` refuse; `turns` lists every turn and `run` refuses one that can't go | `_canTake(turn)`: the turn's *whole* refusal condition, evaluated without running it |
| Nested sends, and their static count per link | the gate | `_mostSends` per link from the gate record; owned members' given-link sends counted after the step | one static count per step and link, including owned members' door sends, read before the step everywhere |
| Shared capacity, room for a batch | the product of the actors | composer `roomy` + `after` (`AdmissionRules.admitsBatch`); app `LinkSystem.publishing` lock + `hasRoom` | one rule, `AdmissionRules`, called by the composer and by the app's edge. It is half true today |
| Exact return address | the compiler (routes), carried in the message | `LinkedRequest(caller, route, address, copy)` built in closures by `_compose(wiring:)`, `AnyHashable` messages | resolved by the compiler into typed routes, recursively through owned holders; agreed |
| Which ready turn runs | the actor's scheduler | none in the check (all turns explored); app `Scheduler` oldest-first, kept by turn | `scheduler.next(of: readyTurnIDs)`, asked only with turns that will commit |

**The smallest types** [recommend; the first five lines exist as `AuthoredDriver`]:
```swift
@TLAModel struct Driver<Model: LinkedModel> {
    @Owned private(set) var model: Model              // the whole owned tree, stepped in place
    private(set) var inbox: [Model._Input] = []       // today capacity 1 by #when(inbox.isEmpty)
    @Service var scheduler: any TurnOrder             // next(of ready: [Model._Turn]) -> Model._Turn, by id
    @Service var links: any LinkRoom                  // room(for: LinkSlots) -> Bool, valid until this step commits
    @Step mutating func deliver() throws              // #when(!inbox.isEmpty && model.accepts(inbox[0]) && links.room(for: Model._sends(inbox[0])))
    @Step mutating func runTurn() throws              // let ready = model.ready(where: links.room); try #when(!ready.isEmpty); model.run(scheduler.next(of: ready))
}
// The product, not a model anyone schedules: [Driver values] + one (inbox, outbox) pair per linked actor,
// which is exactly LinkedComposition's LinkedState(values:, queues:) today.
```
- **A holder needs no composition model of its own.** The owned tree is one `Model`, stepped in place.
  `SlotHolderExpansion` already emits that for one generic member.
- **What stops "a Driver for the Driver"?** The product is not scheduled by a model.
  - In the check, interleaving is a free choice over every enabled step of every Driver.
  - In the app, the OS runs the actors.
  - The only scheduling *decision* is inside one actor: which of its own ready turns goes next.
- **Existing behaviour against this:** the composer is the product. Under answer 2 we recommend generating it from
  the Drivers instead of hand-writing it, so that the check and the app can't drift.

### 15.3 The blocked and enabled cases: who sees what, and what is synchronised

**The ready set, computed once, with stable ids** [recommend]:
- `ready = { t ∈ model._turnList | model._canTake(t) ∧ room(for: Model._sends(t)) }`, keyed by turn id, never by
  position.
- `Model._sends(t)` must be the static most, including what the holder's `@Outputs` handler can send for each output
  the turn can say.
- Add the owned-member idle guard: the holder's inputs and inbox deliveries wait while an owned member's turn can run,
  never for the holder's own process turns. Answers still arrive.
- **The counterexample that rules out positions:** ready lists alternate [t0, t1] / [t1, t2]. Both indices are picked
  forever, yet t0 and t2 never run (ready-turn review, `ready-turn-rule.md`).
- `_canTake` must include every refusal the turn can make before its first write: its own `#when`s, a `#when` that
  reads a pick made inside the turn, nested owned calls and helpers, and room. If the gate can't prove that, it
  refuses to let the holder drive that turn. If `run` refuses anyway, the app traps, with a test.
- **No choice is spent and the scheduler doesn't move before a step can commit.**
  - In the check, `next(of:)` is a `#oneOf` over `ready`, so nothing is spent: it is one branch per ready turn.
  - In the app, the order is:
    1. Take the lock.
    2. Compute `ready`.
    3. If it is empty, mark the actor asleep, release, and recheck on wake. **Wake must cover takes as well as
       arrivals.** An actor blocked only on room must wake when a take frees room in a mailbox it waits on. Otherwise
       the wake is lost.
    4. Ask the scheduler.
    5. Run the turn in place.
    6. Publish every send.
    7. Release.
  - The scheduler's bookkeeping updates only after the commit. A blocked turn is not in `ready`, so it earns no credit
    and loses no place.

**What the actor must synchronise** [code for today's rule, recommend for the rest]:
- One lock held from the room read to the last put, covering every mailbox the step can write and every writer of
  those mailboxes. Today one system-wide lock does this (`LinkSystem.publishing`, `LinkedActor.swift:394-407` and
  `430-446`).
- All of a step's sends are published at once. **Failed approach:** publishing one mailbox at a time let another actor
  take the first send before the second landed. At capacity ≥ 2, the app reordered and refused where the check didn't
  (PR 595, found by TLC).
- If locks ever become per-mailbox, a step must take every target's lock in a fixed order. **[unknown]** Nobody has
  designed that.
- **Room for an answer is part of the request's delivery.** Lock Inventory's outbox together with its inbox and
  Stock's state.

**The blocked case, in the walk above:**
- Inventory's `deliver` is not enabled, because `room(for: sends(remove) + 1 answer)` is false.
- Store's turns are unaffected.
- Inventory's outbox delivery to Store is enabled; its receiver needs no room, because `_answer` sends nothing.
- Under weak fairness of that outbox delivery, step 3 must eventually happen. Then the blocked delivery becomes
  enabled and, under weak fairness of Inventory's inbox, eventually runs.
- **Weak fairness is enough here only because nothing but that delivery writes Inventory's outbox.**
  - If Inventory had its own process, or other senders of outputs, the outbox could refill each time it emptied. The
    delivery would then be enabled only on and off, and WF guarantees nothing.
  - That would need strong fairness, which the gate refuses across actors.
  - [unknown] Whether such a system should be refused, or reported as a liveness risk.

**The enabled case:** with the outbox empty, Inventory's `deliver(remove)` commits in one step. The request leaves the
inbox, Stock stays 0 (or the handler's own result), and `answer(false) → Store@site(Warehouse)` enters the outbox.

### 15.4 What the gate can express today, and the smallest missing primitive

**Today** [code; reviewed PASS at e09d20d0b, with notes]:
- A generic `Driver<Model: LinkedModel>` over one model with `take`, `run`, `accepts` and `turns`, read at a
  `typealias`.
- The driven-member rule (`Gate.drivenMembers`): a member the holder runs itself has no turns of its own, so messages
  arrive at any time.
- A reply drawn from an argument, with a proof that the argument isn't empty. The library `TurnOrder`.
- DrivenBell's composer graph equals TLC's whole graph: 12 states and 15 labelled steps.

**Missing:**
1. `model.ready`, with `_canTake` as the whole refusal condition and turn ids in place of indices. Designed in
   `ready-turn-rule.md`. Its review said "not sound as written", listed the fixes, and none is built.
2. Room readable by the Driver's guard: the `links` service above, a synchronous request answered by the product and
   valid until commit. **[unknown]** Its check reading (the composer answers it from the current queues) has not been
   reviewed.
3. A Driver over a model with `@Linked` members or outputs. Today `_Said` must be `Never`: member outputs trap, inputs
   with payloads through a slot are refused, and a slot holder's state is formalised as strings with no judged gate
   record.

**The smallest primitive:** (1). Without it the scheduler can't appear in the check at all; `#oneOf(model.turns)`
stands in. (2) is needed before a Driver can hold an actor that sends.

**What changes this answer most:**
- **The PR 716 / Q_Quiet counterexample.** The export reserved the static most while Swift and the app used actual
  sends. TLC then reported a stuck mailbox where the app never sticks. Room is either decided from static counts
  everywhere, or it is wrong somewhere.
- **The ready-turn starvation case**, which rules out indices.

**The one labelled transition to pin by hand** [recommend]. Use the middle state S2:
- Inventory's inbox = `[remove@Warehouse]`; its outbox = `[answer(true)@Store.site(Checkout)]`.
- Stock = 0, Checkout at its await with the reply not yet taken, and Warehouse at its await.

Derive the edges out of S2 by hand from the TLA+ meaning, not from either tool:
- `Inventory.receive` must **not** be an edge, because the outbox has no room for the answer.
- `inventory.outputs` (answer to Checkout) **must** be one, and it must lead to a state where the outbox is empty,
  Checkout is past its await with `true`, nothing was sent, and the inbox is unchanged.

This pins the two places where our own builders disagreed in writing:
- whether answers need room (they do, today);
- whether taking an answer and continuing are one step (they aren't, today).

A checker and an export that both changed either one would agree on the wrong graph. Add a second, conditional send
from Checkout after its await, to pin the static-count rule for owned members' sends.

### 15.5 Failed approaches and decisions not written down elsewhere

From the Driver builder; checked against the code where it touches it.
- **`_inputsWaitForIdle` for the Driver:** inputs waited until members were idle, which gave 8 states where TLC's
  actor model gives 12. It was replaced by the driven-member rule (the coordinator's ruling, backed by the owner:
  concurrency and actors are a main reason to use the product). Merge 2 replaced the flag with per-turn
  `_holdsActions`.
- **`#oneOf` inside the composer before the actor-picks base:** it trapped ("only meaningful while a check or a machine
  runs the step"). Picks need `_pickInPlace`.
- **A protocol nested in a generic struct** isn't allowed in Swift, and a top-level protocol is invisible to a macro.
  So `TurnOrder` is a library protocol (`Gate.libraryServices`).
- **`_canTake` by running `_take` on a copy:** it uses up the check's picks.
- **Asking the scheduler by index:** unsound (15.3).
- **Forgetting a departed turn in the Scheduler:** it broke strong fairness for re-paired copies (PR 684 review). A
  turn that leaves keeps its place and its overtaken count.
- **Committing sends one mailbox at a time:** PR 595 (15.3).
- **Undo or rollback of refused steps:** rejected by the owner. A refusal after a write is a compile error.
- **Hand-written stand-ins for services:** rejected by the owner. Replies are generated from their types.
- **`@Policy` for the scheduler:** dropped for a `@Service` scheduler checked alone (the `Scheduler` engine model,
  oldest first, order kept by turn).
- **An empty handed list:** it trapped the check. Fixed at e09d20d0b: the gate refuses such a request unless a test
  before it proves the list isn't empty.
- **Not written down elsewhere:**
  - The Driver's inbox is a plain array, because `Mailbox<Message>` needs `TLAKey` messages and `Model._Input` isn't
    one. Capacity 1 is hard-coded by `#when(inbox.isEmpty)`. [recommend] Make `_Input` a `TLAKey` and use `Mailbox`
    with the `@Linked` capacity.
  - `Gate.drivenMembers` treats only `x.run(arg)` with one unlabelled argument as driving. A member's own `@Action run`
    is a call.
  - An empty ready list needs the author's own `try #when(!ready.isEmpty)`. The gate enforces this for any reply drawn
    from an argument.
  - The composer's answer delivery for a holder with awaits still goes through the old machine
    (`OwnMachine._heldMachine(self)._systemReceiving(...)`, `SwiftBackend+System.swift:1517`). It has to move to the
    struct before `SystemMachine` can be deleted [code; not on any deletion list we have seen].

---

## 16. Exact transition reuse (review of the transition-cache proposal)

Written 26 Dec. A design review with no builds or runs, using the labels from the top of this file. Code read at the
Driver branch @ `e09d20d0b` (the composer) and `claude/composed-checker` @ `838c700f` (`CompositionSide`).

**Verdict:**
- An exact cache keyed this way is sound in principle. We found no wrong "held" that it would add beyond what the
  checker's own state comparison already trusts.
- **Don't build the cache now.** Do three things from the proposal now: record fairness during the first expansion,
  add the S2 test and mutation cases, and take one counting measurement that decides whether a cache can pay at all.

### 16.1 Where to capture a complete, unrouted result

**The narrowest place** [code, `Sources/SwiftTLA/Checker/Links/LinkedComposable.swift`]: the closure each turn and
each delivery passes to `everyPick` (turns at about :668-680, deliveries at :688-713). Capture *inside* that closure,
after `stepping` returns and before `taken(...)` routes anything.
- `everyPick` (`Runtime/AuthoredChoices.swift:109-120`) installs a fresh `ChoiceScript` and runs the closure once per
  pick combination until `script.advance()` is false. Its returned array is the complete enumeration. Cache the
  whole array, never a partial one, so nothing consumes picks twice.
- Per outcome, store the unrouted result:
  - the model's value after the step;
  - `model._said` as typed `[_Said]`, read before `taken` clears it;
  - the owned members' door requests, read from the step's `_AuthoredEffectLog` before
    `owned.lazy.compactMap { $0.door(...) }` maps them to receivers;
  - for a request, the `_answer` reply value without its `LinkedAnswer` wrapper;
  - a `.failed` assertion;
  - and the refusal reasons noted while enumerating (see 16.2).
- On a hit or a miss alike, run the routing (`taken`, `door`, `LinkedAnswer(route:address:copy:retired:)`) and
  `after(...)` in the current context. Room, the busy rule, copies starting and stopping, and the post-step room check
  for owned members' sends (`sendsUncounted`, `LinkedComposition.swift:479-488`) are all global. They must never come
  from the cache.
- `owned.drain(&model)` changes the model's value, so it belongs to the captured part. Mapping what it drains to
  mailboxes belongs to the routing.

### 16.2 Can two identical keys give different results?

Key = (model type with its generic arguments, full actor value, the operation as an input or turn id or typed reply,
run configuration). Within the gate's rules we found no case where the *unrouted* result differs [code + opinion].

What a step body could read besides its value and input, and why each is safe:
- **Picks:** `ChoiceScript.$current`, fresh per `everyPick`.
- **Service replies:** in the check they are picks, so the gateway is never asked.
- **`pendingDeliveries`, `lastOutputs` and `previous`:** the gate allows them only in claims
  (`GateCore/ExprReader.swift:149`, `:525`, and the `readsArrival` check), so no step reads mailbox state.
- **Statics:** constants only.
- **Settings, process positions and kept locals:** stored fields, so they are inside the key.

Each of these, though, does break a careless cache. The tests should catch every one:
1. **A routed result reused in another context.** Two copies of one model type with equal values but different given
   links (`LinkCopies(given:)`). A cache that stored the routed `said` sends to the other copy's mailbox. This is your
   case; capturing before routing fixes it.
2. **The same request from another caller.** The same operation by Warehouse and by Checkout, or by a retired caller.
   Key on the typed input only, and rebuild the `LinkedAnswer` from the current `LinkedRequest`.
3. **The refusal reasons channel.** `RefusalReasons.note` (`AuthoredChoices.swift:98`) is written while picks are
   enumerated. A hit that skips evaluation would drop the reason the report prints for a refused delivery. This
   doesn't make anything wrongly held, but the report text changes. Store the reasons with the outcomes.
4. **Run configuration.** `_applyBeyondCheckedSizes` (task-local, used only by the Checker's own edge) changes which
   inputs are refused. Make it part of the key, or one fixed setting per run, as you proposed.
5. **Identity.** The key's equality is the generated `==` over every stored field. Where that is wrong, so is the
   seen set. The PR 714 review found exactly this hole: an extension adding `Hashable` gave a custom identity, and
   `#check` said held where TLC said violated. So the cache adds no new assumption, but it multiplies the damage of
   the existing one. Use the same key type as the seen set, never `_linkedKey`'s hash alone.
6. **Gate leaks.** If a step manages to read something the gate meant to refuse (the shadowing and extension holes
   in answers 3 and 8), the cache is wrong where the plain checker is only *as* wrong. That is the only new kind of
   risk, and it argues for keeping the full-value comparison and the uncached replay of every finding.

### 16.3 Does it earn its place now? No, for four reasons [opinion]

1. **Nothing measured points at it.** The speed profile we have (answer 6) puts the composed Checker's cost in the
   Checker's own generated engine steps and in `AnyHashable` keys and copies, not in evaluating the author's steps.
   Most of an author's steps are small struct mutations. On a hit, the composer still builds, hashes and stores the
   global successor, so the saving is at most the evaluation itself.
2. **It spends the scarce resource.** Realistic compositions run out of memory before time (answer 6). Every entry
   holds a full actor value and its outcomes, and it competes with the seen set. With eviction it stays correct, but
   its value then depends on a policy we would have to tune.
3. **Delete before abstracting.** We are deleting linked reduction, including `ReductionStorage` and
   `ReductionIdentity`, a cache whose tests were flaky (InventoryCache, StandaloneReduction, LinkedPreparation, noted
   22 Dec). A new cache should arrive only with a measured win.
4. **Timing.** It edits the same closures in `LinkedComposable.swift` that PR 717 and the composed Checker branch are
   both changing. The owner's order is: land 717, move `#check` to the composed Checker with value swaps, then
   delete the old machine (answer 1d). A cache built now conflicts with all three.

### 16.4 Take these now

- **Record fairness during the first expansion.** `CompositionSide.promises(over:states:moves:)` calls `moves(from:)`
  again for every state, which is a second full expansion whenever a temporal claim is checked
  (`CompositionSide.swift`, around :74-92 at `838c700f`).
  - Record each state's enabled, state-changing moves and their fairness conditions when the state is first expanded.
    Keep them separate from the edges actually followed after constraints, as you said.
  - This removes work instead of adding a cache, and changes no claim.
  - It belongs to the composed Checker's owner, after the switch-blocking items.
- **The S2 test and the mutations.** Pin your three bullets by hand, as in 15.4.
  - Mutations: omit the room check, reuse an old return address, keep only the first outcome, and put an assertion
    failure after a successful pick.
  - Add one more: route before caching.
  - These test the composer today, with or without a cache.
- **The measurement, before any cache work.** Add two counters to the composer, with no cache: evaluator calls, and
  distinct (actor value, operation) pairs.
  - Run it on the Ch3 deli, three linked actors. It is the case where a local value (the kitchen's) should repeat
    across the most global states.
  - The ratio is the best possible hit rate. Also measure the share of composer time spent inside the author's
    `_take`/`_apply`.
  - If that share is small, or the ratio is close to 1, the cache can't pay. Stop there.
  - Only if both are large, build the cache at the 16.1 boundary, with the equivalence tests you listed: identical
    states, labelled edges, parallel choices, findings and fairness, and every finding replayed uncached.

### 16.5 Leaves first: agreed, and consistent with answer 1

Your section on leaves agrees with what we measured. A leaf can't be finished before its context without an
environment that covers every caller. The "any sender" environment cost more than the whole system: LibraryDesk
38,872 against 284, and the deli's kitchen alone 315,561 against 314,482 for the whole deli.

So reduction as a first pass waits for the generated holder stand-in (`split-check/COST.md`). A reduction computed
after a check can't save that check, as you say.

## 17. Direction on the one-member design (passed on at the owner's request, 26 Dec)

This section is the coordinator's recommendation. The owner asked for it to be passed on to you. It is not a final decision: the review of your design (section 18, which follows) could change it. **Do not start building the one-member design yet.** That hold covers only this design. You can build on PR 717 (the second merge) and PR 718 (the composed Checker) as soon as their threads have pushed and stopped.

**Recommendation (opinion, coordinator):** the one-member design is the path forward. Reduction comes later, and only as something it has to earn.

Why it fits the project's rules (opinion):
- *The machine you check is the machine you run:* the app, the check and the TLA+ export would all follow one set of composition rules.
- *Resolve meaning once:* the mailbox, room and scheduling rules are written in four places today (export ModelReader, SystemMachine, LinkedComposition, LinkedActor). This makes them one.
- *Delete before abstracting:* each step must remove the copy it replaces. If the old copies stay, the design is a fifth copy and has failed.
- *SwiftTLA built in SwiftTLA:* the rules become a model that SwiftTLA checks, which is the project's finish line.

Order (recommend):
1. Land PR 717 (the second merge).
2. Switch `#check` to the composed Checker and delete the old checker.
3. Move the composition rules into one model, one rule at a time, deleting the old copies as you go (each step deletes what it replaces).
4. Only then try reduction (invariant slicing or anything else) on top.

Reduction rule (recommend): a reduced check never says "held" on a guess. Where its conditions are not shown to hold, it falls back to the full check, or says "undecided" if that is too big. Stuck mailboxes, unaccepted messages and `isIdle` claims always take the full check. It must show real savings on the deli before it stays.

Soundness (unknown): the design is paper only, with no build, test or TLC run behind it. One shared rule removes the gaps between copies, but it can also be wrong everywhere at once, so hand-counted examples, TLC comparisons and outside break-reviews are still required. The part trusted least is the "preparation" step (deciding whether a step can run before running it), which is new compiler work that much of the design rests on.

## 18. Review of the one-member design and the invariant slicing study (26 Dec)

Read only: no build, test or TLC run. Checked against the Driver branch @ `e09d20d0b`, the soundness review reports
and the deli and Scheduler sources. Labels: code, measured (from earlier reports), opinion, unknown.

### Verdict (opinion)

Accept the direction, sections 4, 5 and 8 nearly as written, and the reduction ordering in section 9. Change two
things before building: drop the new "preparation" pass in section 3 (the checks-before-writes rule already makes
trying a step safe, and the runtime already works that way), and be explicit that one library model removes
three of the four copies, not four. The section 6 counts I could check agree with the reviews. Section 8 holds one
real decision for the owner (nested fairness); the other three are already settled or follow from rules.

### 18.1 Section 3, "preparation" (change)

- **What already exists (code/decided):** the checks-before-writes rule (compile error for any refusal after a write)
  already splits every step into a refusal prefix and a write-only body. The ready-turn rule (`_canTake` is the whole
  refusal condition, keyed by turn id) is designed and reviewed but not built. So preparation is not a new idea; it
  is the unbuilt ready-turn rule plus picks.
- **The new part is pick-dependent guards** (a `#oneOf` followed by a `#when` on the pick). In the checker,
  `everyPick` (AuthoredChoices.swift:109) already enumerates every pick, and `RefusalReasons.note` is written during
  that enumeration, so the checker side is cheap to get right. In the app, "offer the turn only if some binding is
  allowed, and spend no pick" means evaluating the prefix over the whole pick domain before every offer. That is a
  cost on the app's hot path (no measurement) and a second walk over picks that the app does not do today.
- **The app may not need preparation at all (code).** `LinkedActor.runTurn` and `deliver` (Driver branch,
  Runtime/Links/LinkedActor.swift:367-420) already *try* the step: `model._take(turn)` returns false on a refusal and
  the actor moves on. Because no refusal can follow a write, a refused try changes nothing, so "try" is safe without a
  separate prefix. The one thing a try spends is a pick drawn before the refusal; that affects seeded replay, not what
  the app can do. So for the app, generate nothing new: keep try-and-skip. For the checker, the ready set is the set of
  turns with at least one successful `everyPick` branch, which the first expansion already computes.
  Trying turns in the scheduler's order and running the first that succeeds picks the same turn as "oldest ready
  first", so turn-keyed fairness is kept (opinion; the review of PR 684 is the relevant evidence).
- **Recommend:** no new prefix-lifting pass in the gate. Checker: ready set from the first expansion. App: try in
  order and skip a refusal. Generate a separate `_canTake` only if a measurement shows refused tries cost the app real
  time. Keep the rule that nothing before the first write calls the gateway. Drop the plan to refuse pick-dependent
  guards on driven turns; with try-and-skip they need no special case.
- **Keep (agree):** one expansion that also records fairness (removes the second expansion in
  `CompositionSide.promises`, composed-checker :74-92); a scheduled turn that refuses after preparation is an engine
  defect, not a finding.

### 18.2 Does one library model replace all four copies? (change the claim)

- **Export (ModelReader):** yes in principle, but only after gate capabilities 1-4 in section 5 exist. Today the gate
  refuses generic structs (code), and generics work is only partly built. The export of a specialized library model
  must avoid the giant inlined action: the Checker self-check export wrote a 1.7 MB expression and TLC stalled after
  about 160 states (measured). Named, shared TLA+ definitions (your capability 4) are required, not optional.
- **AdmissionRules (code, Sources/EngineModels/AdmissionRules.swift, 27 lines):** it is already shared by
  SystemMachine, LinkedComposition, Mailbox, LinkRules and LinkLocks, and shows the limit of sharing predicates: each
  function combines booleans (`operationMatches`, `sameCaller`, ...) that every copy still computes itself. Extending
  it does not remove a copy. The copy goes only when the inputs (routes, callers, retirement) come from the one model.
  Agree that `admitsBatch` lets a batch overfill an empty mailbox on purpose (so NoQueueOverfill can report it), and so
  cannot enforce the gate rule "a static need above capacity is a declaration error".
- **SystemMachine:** removed by the `#check` switch, not by this design (agree with your row 1).
- **LinkedComposition / LinkedComposable:** yes, this is the copy the design truly replaces.
- **LinkedActor:** no. The lock, sleep, wake and "can anything run" recheck stay hand-written Swift at the actor edge
  (your row 4 says so). That code decides when a step may run, so it remains a fourth place where the rules can drift.
  Recommend: the edge asks the generated model for its ready set and room, and never computes either itself; a test
  records app runs and checks each step is an edge of the checked graph.
- **Independent evidence (opinion):** with one source, the four surfaces can no longer disagree, so disagreement stops
  being a signal. The hand-counted graphs, mutations and TLC on small hand-written models are then the only independent
  check. Keep them outside the generated path, as section 6 says.

### 18.3 Section 6 counts against the reviews

| Case | Design says | Reports say | Status |
|---|---|---|---|
| OwnTick | 4 states, 4 edges | composer 4/4 states, 4/4 edges, exact to TLC; old checker 3/2 (review-merge2) | agrees (measured) |
| C_Circ | 8 states, stuck | TLC NoStuckMailbox violated at 8 states; Swift held (RECHECK-bd765b72) | agrees |
| G_LOnce | 16 states, 32 edges | 16/16, 32 edges (34 at an older head) | agrees |
| QHost | 4 states, 3 edges | TLC 4; `#check` 5 (review-merge2 recheck) | agrees with TLC |
| Q_Quiet | jam after 4 | TLC stuck at 4; Swift held at 6 | agrees |
| GOwnHold, GLinkHold, GHandler | 43/40, 93/88, 76/72 edges | same numbers in the copies reviews | agrees |
| L_PingT | 10 states, 20 edges | TLC graph 10 states, 20 edges, 2 never-deliver states (review-room-rule graph-all.txt, main and shapes) | agrees (measured) |
| Inventory S0-S5, H_Poke, H_Ask, T_LC_Reopen, ready positions, PR 684 | witnesses | match the rulings in sections 13 and 15 and review-684 | agrees as witnesses; no counts checked |

### 18.4 Section 7, replacement order

Agree that row 1 (SystemMachine) goes with the `#check` switch and that value swaps must work on the composed Checker
first (decided). Agree with "change each operation across all consumers together". Add: rows 2-4 start only after
PR 717 and PR 718 have landed and the old checker is deleted; each row's PR deletes the copy it replaces in the same
PR (project rule), and a row that only adds code says why.

### 18.5 Section 8, which decisions are the owner's

1. **Nested fairness: the owner's.** Lifting marks through owned paths changes what existing models promise.
2. **Reply capacity: already settled.** Keep the shared outbox (section 15 and your section 4). Not a new decision.
3. **Contention and progress: follows from rules.** No strong fairness across actors is already refused; "undecided"
   instead of a guess is the stated rule. Report only.
4. **Incomplete checks: follows from rules** ("be precise about what we know"). Not a decision.

### 18.6 The invariant slicing study (spot checks)

- **Scheduler (code, Sources/EngineModels/Scheduler.swift):** the slices are right. `pick` updates `order` from
  `order` and `ready` only; `ready` depends on `present`; neither reads `ran` or `overtaken`. Your count of 63 states
  for two turns, and 45 without `overtaken`, follows from the code by hand. I agree the overtaking claim needs all 63,
  so splitting the claims costs more than one 63-state check.
- **Deli chapter 3 (code, Documentation/TheInfiniteDeli/Sources/03/Deli.swift):** 8 fields confirmed (Van 2, Kitchen 4,
  Counter 2). Direct reads match: `firstInFirstOut` grill and rail, `neverOversold` onHand and rail, `rightSandwich`
  toGoWindow, `noBuzzerTwice` rack. Closure keeps all 8, as you say.
- **Chapter 1 and 2 (code):** Chapter 1 has 13 invariants over `lastTicket`, `nowServing` and, in the last two models,
  `sandwiches`; most read `previous`, as you say. Chapter 2 has 4 fields (Kitchen rail, grill; Counter rack,
  toGoWindow). Your direct and closure counts match.
- **Missing in the study:** mailbox contents and room guards are state and reads too (the kitchen's `@Linked(capacity: 5)`
  queues). A slice of a linked model must keep every mailbox that a kept field's step reads or waits on. That only
  makes slices bigger, so it strengthens your conclusion.
- **Conclusion (agree):** 3 of 25 invariants shed fields, all in Scheduler. Slicing is not worth building before the
  switch.

### 18.7 Section 4 against the runtime today (code, Driver branch)

- **One lock for everything (change):** the design says every step enters the system lock before reading room and
  the ready set. `LinkedActor.runTurn` runs a step that sends nothing, with no copies, outside the lock; the comment
  argues it changes only the model and the head of its own mailbox. Either keep that fast path and write its argument
  into the design (it is exactly the kind of exception a break-review should attack), or drop it and measure.
- **Turns that hold actions run first (code):** the actor runs those before any delivery, so the app does less than
  the check allows. That is allowed by the rule "the app can't do anything the checker can't", and should be named in
  the design as a scheduling difference, not a semantic one.
- **Scheduling:** today the actor uses round robin unless the model asks for strong fairness, and then oldest first.
  The design's "one Scheduler, oldest first" changes the app's order for weak-fair models. Allowed (scheduling may
  differ), but say so.

### 18.8 Not checked

- No row of the 195-shape table, and no full graph for the Inventory S0-S5 example (checked as a witness only).
- Gate capabilities 1-4 against the generics branch. Known from the Driver branch (code): the gate reads
  `typealias X = AuthoredDriver<FadingBell>` and the macro emits holders of type-parameter members, but no record
  parameterized by a member's operations exists. Unknown beyond that.
- CheckpointCoordination in the study.
