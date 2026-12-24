# SplitCheck prototype

Check a composed system one model at a time. At each linked wall, the neighbour is replaced by a **stand-in
generated from its code**, and the neighbour itself is checked against **any sender**. Any finding from a piece is
**replayed against the real system**; if the replay fails, the claim is **checked in full**. Not product code.

Background: the reduction study, https://claude.ai/artifact/7fF7HPvGk2dBEzXzkTPHuL (sections 3 to 6).

## Law

Anything that compiles should work. A split check may say *held* only when the soundness argument below covers it;
otherwise it says *checked in full* (or *not decided*) and why. Never a false *held*, never a false *violated*.

## Pieces of one wall

A wall is `@Linked(capacity: c) var m = M()` in a holder `H` (the holder may also pass it to owned members, as
`Counter(kitchen: \Self.$kitchen)`). The generator `split-gen` reads the module's Swift source (SwiftSyntax) and
writes three ordinary SwiftTLA files into `Systems/<Name>/Split/`:

1. **`MStandIn`** — a copy of `M` that keeps only what can leave it.
   - *Kept fields*: the smallest set closed under data flow that contains every field read in the payload of an
     `outputs.x(...)` call, in the payload of a `$link.send(...)` to a kept member, or in a value assigned to a kept
     field (including through local `let`s, pattern bindings such as `case .cooking(let slip)`, and arguments).
     Control flow does not keep a field.
   - *Dropped fields*: all others. Also dropped: linked members of `M` whose `@Outputs(of:)` handler only writes
     dropped fields, together with that handler and every `send` to them.
   - Statements that only write dropped fields or send to dropped members are removed.
   - `if c { A } else { B }` where `c` reads a dropped field: if both branches are now empty, remove it; otherwise
     replace `c` with `try #oneOf([true, false])` and keep the branches. `switch` over a dropped value: each case
     becomes a branch of a nested `#oneOf` choice. Loops over dropped state: refuse the wall (fall back to full).
   - `try #when(c)` where `c` reads a dropped field: removed (the step may run more often). Record it: the
     wall then needs a liveness fallback for that step (see Liveness).
   - Kept as written: `@Outputs` enum, nested non-model types, actions, processes, steps, fairness marks.
   - Not copied: `M`'s own claims (they are checked on M's side).
   - Header comment lists each dropped field and each replaced site with `file:line` and the original text, and
     each replaced condition carries `// file:line original` on its line.
2. **`HWith<M>StandIn`** — a copy of `H` and of every model in `H` that names `M` (for example `Counter`), renamed with
   the suffix `With<M>StandIn`, with `M` replaced by `MStandIn` (types, `M.Call`, initialisers). Claims kept.
3. **`MHarness`** — the real `M`, held `@Owned`, fed by any sender and drained by a fair taker:
   - One message type per public `@Action` of `M`, a struct named after the action (`Accept`) with the action's
     labels as fields, `FormalCollectionElement`. (Enums with payloads cannot be collection elements yet.) With
     several actions: `struct Message` holding a `kind` enum plus one field per distinct parameter name and type,
     filled with the first value of its domain when unused. Generator agent: pick the simplest shape that builds.
   - `door: [Message]` (at most `c`), `deliveredParity: Bool`, `senderBrokeAGuard: Bool`.
   - One `@Action send<Action>(…)` per message, unfair, `#when(!senderBrokeAGuard && door.count < c)`. Parameter
     domains as in `M` (types that are `CaseIterable`/`Bool`, or the same `@In`).
   - `@Fair @Action deliver()`: `#when(!senderBrokeAGuard && !door.isEmpty)`, `let message = door[0]`, then the
     leading `#when` guards of the `M` action with `self.` fields qualified as `m.` and parameters taken from the
     message, then `try m.action(...)`, then `door.remove(at: 0)` and flip `deliveredParity`. The member call comes
     before the harness's own writes: the gate refuses a `#when` (inside the member) after an assignment.
   - `@Fair @Action setAsideRefused()`: true when the front message fails one of those guards; sets
     `senderBrokeAGuard` (the run stops sending and delivering).
   - `@Outputs(of: \Self.m)`: an empty handler. Outputs leave the wall in the same step; the holder's side checks
     what it does with them. (A handler with a `#when` is refused: it runs after `M`'s assignments.)
   - Claim `@AlwaysEventually var everyMessageLeavesTheDoor: TotalMap<Bool, Bool>` =
     `TotalMap(keys: [false, true]) { parity in senderBrokeAGuard || door.isEmpty || deliveredParity != parity }`
     (if deliveries stop with a message waiting, the parity stops changing and one entry stays false).

Build notes: model files import `SwiftTLA` and `SwiftTLAMacros`; nested structs used in arrays or sets conform to
`FormalCollectionElement`; shared enums live in `Sources/SplitShared` with `@TLAShared` and are registered in
`Sources/SplitPlugin/Plugin.swift`; each system declares `macro TLAModel` from `SplitPlugin` (see
`Systems/SmallDeli/Model.swift`).

`Systems/SmallDeli/Split/` holds the expected output for the small deli, written by hand. The generator must
produce the same models (formatting may differ).

## Where each claim is checked

| Claim | Checked in |
| --- | --- |
| `H`'s claims and claims of models `H` owns | `HWith<M>StandIn` |
| `NoUnacceptedMessage`, stopping, stuck | the full check (see Claim kinds) |
| `M`'s claims and claims of models inside `M` | `MHarness` |
| `everyMessageLeavesTheDoor` (the stand-in's door promise) | `MHarness` |

A system with several walls: split one wall at a time (the prototype handles one wall per system; more walls are
future work and fall back to full).

## Soundness: what a split result may say, and every assumption it rests on

The argument is written and attacked independently by the thread "Prove our checks are sound", in project files
`soundness/ARGUMENT.md` (sections 3 to 5); its regression cases are `soundness/round2-cost/CATALOG.md`. This file
follows that argument. Where the two differ, ARGUMENT.md wins and this file is out of date.

**Result words.** A split result says *held (by pieces)* only for a claim kind listed as decidable below, and only
when every premise and rule for it was met. Otherwise it says *checked in full* (the full check's own answer), or
*undecided* with the reason when the full check cannot finish. A finding is reported only after replay on the full
system breaks the same claim on real states. Nothing else may say *held* or *violated*.

### Premises (one wall: holder `H`, member `M`, stand-in `S`, harness environment `E`)

- **P1 the stand-in covers the member.** Every behaviour of `M` with any environment, seen at the wall and at what
  claims read, is a behaviour of `S` with that environment. Today asserted by the generator's construction only.
  Planned: check it each time on `M`'s side as edge inclusion over the harness's own graph (~0.2 s on the deli,
  ARGUMENT.md section 3), so a generator bug gives a failed premise, never a wrong *held*.
- **P2 holder side.** `H ∥ S` satisfies `H`'s claims and the derived promise `□D` (what `M` compares in incoming
  messages). Checked by `HWith<M>StandIn`.
- **P3 the environment covers the holder.** Everything `H` does at the wall (what it sends, batches up to its
  `_sends`, when it drains `M`'s outputs, what it refuses) is something `E` does. Planned: edge inclusion on the
  holder side's own graph.
- **P4 member side.** `M ∥ E` satisfies `M`'s claims. Checked by `MHarness`.

From P1 and P2, `H ∥ M` satisfies `H`'s claims and `□D`; from that, P3 and P4, it satisfies `M`'s claims. This is
the one-way assume-guarantee rule applied twice (sound for safety; not circular).

### Assumptions (each one is a way the result can be wrong if it fails)

- **A1 semantics.** The split pieces and the full check run under the same rules for doors, outboxes, refusal,
  room, the quiet rule and fairness. Open: the prototype's door blocks on a guard in `deliver`; the composer treats
  a refused delivery as a finding and needs room in nested mailboxes (ARGUMENT.md section 3, last paragraph). The
  door's meaning must be settled before split sizes describe the product.
- **A2 one wall, two parties.** Exactly one sender (`H`) reaches `M`'s inbox and `M` has no other sender. Several
  senders into one inbox (copies, two holders, an owned member of `H` sending too, a ring) break the one-way
  argument: such walls go to the full check (catalog S3, L5).
- **A3 the claim can be read on its side.** A claim is checked on a side that can read everything it reads.
  A claim of `H` that reads `M`'s state, `isIdle`, `pendingDeliveries`, or anything under `M` cannot be split:
  reading `isIdle` or `pendingDeliveries` counts as reading every guard, wire and member under it (catalog S2).
- **A4 data.** "Any menu" (any number of values) only when no count or size of a collection holding the value is
  used; otherwise "held for this menu" (catalog S4).
- **A5 the generator's rules are applied as written,** including the fixes below. P1 and P3 checks make this
  assumption unnecessary once built.

### Claim kinds

| Claim kind | Split may decide | Why |
| --- | --- | --- |
| Invariants and step claims of `H` | *held* on the H side; finding only after replay | P1, P2 |
| Invariants and step claims of `M` | *held* on the M side; finding only after replay | P1 to P4 |
| `@Reachable` | *not reached* is final on a side only if that side covers the full system (P1/P3); *reached* only after replay (red team RedTeamReachable) | a free choice can reach what the real system can't |
| `NoUnacceptedMessage`, stopping, stuck, "every input leads to idle" | never by pieces: full check | deadlock properties are not kept by a stand-in with more behaviours (catalog S1; systems ThermostatBugCancelStuck, ParkingLotBugGhostDeparture; red team RedTeamRefusal, RedTeamChoice) |
| `NoQueueOverfill` | on the sender's side, with batches | catalog S6 |
| Eventually claims (`@AlwaysEventually`, leads-to) | only by the rounds rule below; otherwise full | circular fairness (catalog L1 to L5) |

### Rules the generator and the kit must follow (from the attacks)

- **R1 guards stay.** Every field read by a `#when` of a public `@Action` of `M` is kept, as is every field that
  decides whether an action can refuse (the set of a `#oneOf`/`#choose`, a call that can refuse). (RedTeamRefusal,
  ParkingLotBugGhostDeparture.)
- **R2 returns are sinks.** A value returned from an action or a step that leaves `M` keeps what it reads.
- **R3 a guard is split at its top-level `&&`;** only conjuncts reading dropped fields go. Literal removal of the
  whole guard can make the stand-in trap (LibraryDesk).
- **R4 freed steps are unfair.** A step that lost a guard conjunct, chooses over dropped state (`#oneOf`, `#choose`),
  lost a send or an owned call, or reads a "something else" value under data reduction, is not fair in the stand-in
  and creates no obligation. (RedTeamStuckChoice, catalog DataRed.)
- **R5 the harness holds `M` as `@Linked(capacity: c)`,** with the wall's capacity, not `@Owned`: an owned member's
  process blocks its holder's inputs and its outputs never wait, so the harness takes inputs at other times than
  the real system (RedTeamOutbox, ThermostatBugEagerVent). Its output handler keeps exactly the output cases `H`
  keeps. Refusals then show as `NoUnacceptedMessage` in the harness, which go to the full check (above).
- **R6 the environment sends batches** up to `H`'s `_sends` per step, and may drain outputs late (catalog S6).
- **R7 a choice in a process body goes in a step** (`let b = try #oneOf([true, false]); return b`): the gate refuses
  a branch on a fresh choice in a process body.
- **R8 parameterless actions** get a message with a `kind` field only; an empty struct is refused by the gate.
- **R9 after a refusal the harness stops sending but keeps running** (`afterRefusal`), so the check does not end as
  *stopped* with every claim undetermined (ParkingLot, LibraryDesk, Thermostat M sides).
- **R10 a failed door promise or derived promise is not a finding by itself:** it voids the other side, whose claims
  go to the full check.

### Eventually claims: rounds per step

Each fair step of the stand-in becomes an obligation on the real `M`. Discharge obligations in rounds: round 0 proves
an obligation with no fairness assumed of any stand-in or open wall; round k may assume a stand-in step is fair only
if its obligation was proved in an earlier round. Open walls: input from outside is unfair, output to outside may
find the mailbox full. A claim is *held* by pieces only if every fairness it used was proved; a failed obligation
removes *held* from every claim that used it. What is left goes to the full check or is *undecided*. The fairness
words are the same as the full check's (WF/SF). The study's liveness numbers drained the door with a fair taker
assumed of the holder, which is the circular rule: they must be re-run under rounds.

### Not split at all (full check, report says why)

A wall with several senders, a ring of links, copies sharing an inbox, a linked member inside the member (`M`
holding its own link: the generator only splits top-level walls; nested walls are full), a claim that reads across
the wall, a wall the generator refuses (loops over dropped state and the other refusals listed by `split-gen`).

### What the prototype code does today

The generator and kit were written before the attacks. Today they implement the original rules: R1, R4 (beyond
`#when`), R5, R6, R9 and the claim-kind table are **not** implemented yet; R2, R3, R7, R8 are partly handled by hand
in the systems. The kit decides liveness by the full check and replays safety findings (R10 for the door promise is
by hand). So **no split result from this branch may be read as *held* by the argument above** until those rules
land; the comparison tables below say which verdicts agreed with the full check, which is evidence, not proof.

## Replay and fallback (SplitCheckKit)

- A safety finding in a piece: take the shortest run in that piece (own breadth-first search over the generated
  machine's `successors()`), project each state to the fields that piece shares with the full system
  (`describeFieldsForReport` names), and search the full system for a run with the same sequence of projected
  states (stuttering allowed). Found: report it as real, with that run. Not found: check the claim in full.
- A piece that could not be generated (a refused wall) or a liveness finding: check in full.
- Projection, from real `describeFieldsForReport` output: a model's own fields are named `role.self.x` only when it
  has members of its own, so the real kitchen's `kitchen.self.rail` is the stand-in's `kitchen.rail`. Names are
  compared without their `self` parts (`fieldPath`), and the projection is the paths both sides have (holder:
  `counter.rack`, `counter.toGoWindow`, `kitchen.rail`, `kitchen.grill`, `kitchen.inputs waiting`,
  `kitchen.outputs waiting`; member: every `kitchen.*` field including the van's). Values print without type names,
  so the stand-in's `Slip(number: one, item: blt)` already equals the kitchen's; values naming a stand-in type are
  renamed anyway (`standInRenaming`). The replay must also end where the full system's own claim fails, so a found
  run is a counterexample of the full system, not only of the projection.
- Every report row says where the claim was decided: *split (H side)*, *split (M side)*, *replayed*, *full*.

## Comparison

Every system also runs a full `#check` when it finishes within the limit, and the test fails if any split verdict
differs from the full one. Planted bugs: each system has variants that must be found, by the split or by the
fallback, and variants that must hold.
