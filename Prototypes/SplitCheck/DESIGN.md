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
writes three ordinary SwiftTLA files into `Systems/<Name>/Split/` (or the folder given by `--output-dir`):

1. **`MStandIn`** — a copy of `M` that keeps only what can leave it, and every guard (R1 to R4, R7).
   - *Kept fields*: the smallest set closed under data flow that contains every field read in the payload of an
     `outputs.x(...)` call, in the payload of a `$link.send(...)` to a kept member, in a value assigned to a kept
     field (including through local `let`s, pattern bindings such as `case .cooking(let slip)`, and arguments), in a
     value an action or a step returns (R2: a step's value steers the process), and (R1) everything that decides
     whether a public `@Action` of `M`, or a method it calls, can refuse: what a `#when`, a `#oneOf`/`#choose` set
     or a refusing call (a call under `try` other than `$link.send`) reads, and the `if`/`switch`/`guard`/loop
     conditions around it. A `$link.send` is held back by a full queue, not refused: what decides it is not kept,
     and a dropped send makes its step unfair (R4). Other control flow does not keep a field.
   - *Dropped fields*: all others. Also dropped: linked members of `M` whose `@Outputs(of:)` handler only writes
     dropped fields, together with that handler and every `send` to them.
   - Statements that only write dropped fields or send to dropped members are removed.
   - `if c { A } else { B }` where `c` reads a dropped field: if both branches are now empty, remove it; otherwise
     replace `c` with `try #oneOf([true, false])` and keep the branches. `switch` over a dropped value: each case
     becomes a branch of a nested `#oneOf` choice. Loops over dropped state: refuse the wall (fall back to full).
     In a process body (R7) the `if`'s choice goes in a new step, `let splitChoiceN = try await splitChoiceN()`,
     with `@Unfair @Step private mutating func splitChoiceN() throws -> Bool { let choice = try #oneOf([true,
     false]); return choice }`; a `switch` over dropped state in a process body refuses the wall.
   - `try #when(c)` where `c` reads a dropped field (never a public action's guard, by R1): split at its top-level
     `&&` (R3); only the conjuncts that read dropped state go, the rest and the reason string stay. A `c` whose top
     level has `||`, `?:` or `=` is one conjunct.
   - R4: a step, action or handler that lost a guard conjunct, a send or a refusing call, or chooses over dropped
     state (a replaced `if`/`switch`, or a removed `let x = try #oneOf(...)`/`#choose`), itself or in a helper it
     calls, is not fair in the stand-in. A step gets `@Unfair` (process steps are fair by default) and loses
     `@Fair`; an action loses `@Fair`; a `@Fairness` property naming one is removed; `@Fair` on the model struct is
     removed. A handler and an action's delivery from the inbox are deliveries, always fair, and cannot be marked:
     they are listed, and liveness that needs them is not decided by pieces. A process body that would itself lose
     something refuses the wall (a turn of a process body is no step that can be marked).
   - Kept as written: `@Outputs` enum, nested non-model types, actions, processes, steps, other fairness marks.
   - Not copied: `M`'s own claims (they are checked on M's side).
   - Header comment lists each dropped field, each replaced site and each removed guard conjunct with `file:line`
     and the original text, each field kept only by R1 (`kept f: decides a refusal at file:line`), and one
     machine-readable line per unfair step: `// split-gen: unfair <name> because <reason>; <reason> [<mark change>]`.
     Each replaced condition carries `// file:line original` on its line.
2. **`HWith<M>StandIn`** — a copy of `H` and of every model in `H` that names `M` (for example `Counter`), renamed with
   the suffix `With<M>StandIn`, with `M` replaced by `MStandIn` (types, `M.Call`, initialisers). Claims kept.
3. **`MHarness`** — the real `M`, held as in `H` (R5), fed by any sender in batches (R6):
   - `@Linked(capacity: c) var m = M()`, with the wall's attribute and capacity: `M` takes messages from its inbox
     between its own process steps and its outputs wait in its outbox, as in the real system.
   - One `@Action send<Action>(…)` per public `@Action` of `M`, unfair, whose body is
     `try $m.send(.action(label: value, …))`: the delivery is the harness's action putting the message into `M`'s
     inbox, and the inbox's own delivery step (weakly fair, as everywhere) takes it to `M`. Parameter domains as in
     `M` (types that are `CaseIterable`/`Bool`, or the same `@In` with `Self.` read as `M.`). No message type: a
     parameterless action is `try $m.send(.ping)` (R8 holds by construction).
   - R6 batches: `k` = the most messages `H` puts into `M`'s inbox in one step, read from `H`'s code (see below);
     for every sequence of 2 to `min(k, c)` actions one more action `send<A>Then<B>…` sends them all in one step,
     parameters numbered by position (`number1`, `item2`). A batch larger than `c` overfills an empty inbox, which
     is `NoQueueOverfill` on `H`'s side. The header says `// split-gen: batch <n> because …`.
   - `@Action afterRefusal()`: `try #when(true)`, a step that changes nothing (R9), so a refused message (a full
     inbox behind it) does not end the run as *stopped*. The harness cannot see a refusal (own code cannot read a
     linked member), so it does not stop sending; messages behind a refused one just wait.
   - `@Outputs(of: \Self.$m)`: one arm per output case of `M`. A case `H`'s handler drops (by the gate's rule: an
     arm that is only `break`, names the case without a payload test and has no `where`) is `case .x: break` and is
     dropped before the outbox, as in the real system; every other case is `case .x: try #when(takingOutputs)`,
     so it waits in the outbox until the harness's handler step takes it (outputs may be drained late, R6). The
     harness's own field `takingOutputs` (false at the start) is switched by an unfair input `switchTaking()`: a
     delivery is weakly fair, so a plain `try #when(true)` arm would be a fair drain, and the holder may never take an
     output (R14, attack630 Drain.tla). The header lists both sets.
   - Refusals: a message `M` refuses fails `NoUnacceptedMessage` in the harness, which goes to the full check
     (R5, R10). There is no door, parity or `senderBrokeAGuard`, and no door claim.
   - `H`'s sends per step: a step is an action of `H`, a process step or process turn, or a delivery from a linked
     member's outbox (its handler), anywhere in `H`'s owned tree. `$m.send` and a typed request through the bound
     role count 1; an owned member's action counts its sends plus, per output it says, what `H`'s handler for that
     member does (same step); a step awaited by a process counts on its own; branches count their larger side, for
     sends and outputs separately (an upper bound). A send in a loop or a closure, or a recursive call, refuses the
     wall, as does a linked member of `H` given the wall's role (two senders, A2).
   - `M` with no public action gets no send actions (only its processes run). An action that returns a value is a
     typed request: refused (the harness would need a process to ask it).

Build notes: model files import `SwiftTLA` and `SwiftTLAMacros`; nested structs used in arrays or sets conform to
`FormalCollectionElement`; shared enums live in `Sources/SplitShared` with `@TLAShared` and are registered in
`Sources/SplitPlugin/Plugin.swift`; each system declares `macro TLAModel` from `SplitPlugin` (see
`Systems/SmallDeli/Model.swift`). `Split.gen/` folders are excluded from the system targets (Package.swift).

`Systems/<Name>/Split/` is split-gen's output for every system it splits (written with `--output-dir
Systems/<Name>/Split`; the golden test checks the deli's against the generator). Exceptions: the `Catalog*` systems keep
their hand-written `Split/` (they encode the catalog's exact environment; see "What the prototype code does today"),
`RedTeamReserve` keeps its hand-written holder side and stand-in because split-gen refuses its wall (a typed request),
and `HarnessAfterRefusal` and `RedTeamLibrary` (no wall of their own) keep split-gen's output in `Split.gen/`, which is
not built.

## Where each claim is checked

| Claim | Checked in |
| --- | --- |
| `H`'s claims and claims of models `H` owns | `HWith<M>StandIn` |
| `NoUnacceptedMessage`, stopping, stuck | the full check (see Claim kinds); in `MHarness` a refusal shows as `NoUnacceptedMessage` and goes there too |
| `M`'s claims and claims of models inside `M` | `MHarness` |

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
  claims read, is a behaviour of `S` with that environment. Checked by the kit each time
  (`checkStandInCoversMember`): edge inclusion over the harness's own graph, each step classified by its kind in the
  machine (R11), so a generator bug in the stand-in gives a failed premise, never a wrong *held*.
- **P2 holder side.** `H ∥ S` satisfies `H`'s claims and the derived promise `□D` (what `M` compares in incoming
  messages). Checked by `HWith<M>StandIn`.
- **P3 the environment covers the holder.** Everything `H` does at the wall (what it sends, batches up to its
  `_sends`, when it drains `M`'s outputs, what it refuses) is something `E` does. Checked by the kit
  (`checkEnvironmentCoversHolder`): the holder side walked in step with the harness's environment, state by state
  (R12).
- **P0 the pieces are the system's.** The holder's piece is `H` with `M` replaced by `S` and nothing else; the harness
  holds `M` as `H` does and drops what `H` drops; `H` gives the wall's role to no other member (A2). Checked by the kit
  on the declarations (`checkPiecesAreTheSystems`, R13). P1 to P4 are about the pieces that ran, so all rest on P0.
- **P4 member side.** `M ∥ E` satisfies `M`'s claims. Checked by `MHarness`.

From P1 and P2, `H ∥ M` satisfies `H`'s claims and `□D`; from that, P3 and P4, it satisfies `M`'s claims. This is
the one-way assume-guarantee rule applied twice (sound for safety; not circular).

### Assumptions (each one is a way the result can be wrong if it fails)

- **A1 semantics.** The split pieces and the full check run under the same rules for doors, outboxes, refusal,
  room, the quiet rule and fairness. The generated harness now holds `M` linked (R5), so its side runs under the
  composer's own rules (a refused delivery is `NoUnacceptedMessage`; nested mailboxes need room). Every system's
  `Split/` is now generated by these rules and re-measured (RESULTS.md); the study's split sizes used the blocking door
  of the old harness (ARGUMENT.md section 3, last paragraph) and do not describe the product.
- **A2 one wall, two parties.** Exactly one sender (`H`) reaches `M`'s inbox and `M` has no other sender. Several
  senders into one inbox (copies, two holders, an owned member of `H` sending too, a ring) break the one-way
  argument: such walls go to the full check (catalog S3, L5).
- **A3 the claim can be read on its side.** A claim is checked on a side that can read everything it reads.
  A claim of `H` that reads `M`'s state, `isIdle`, `pendingDeliveries`, or anything under `M` cannot be split:
  reading `isIdle` or `pendingDeliveries` counts as reading every guard, wire and member under it (catalog S2).
- **A4 data.** "Any menu" (any number of values) only when no count or size of a collection holding the value is
  used; otherwise "held for this menu" (catalog S4).
- **A5 the generator's rules are applied as written,** including the fixes below. P0, P1 and P3 make this
  assumption unnecessary for invariants: a stand-in that does less than the member fails P1, an environment that does
  less than the holder fails P3, a holder copy or harness that is not the system's fails P0 (attack630: AttackPhantom,
  AttackEnvGuard2, AttackRoomCopy). It still matters for what the kit does not check: the stand-in's fairness marks
  (R4), which only eventually claims would use, and they go to the full check.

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
- **R11 P1 classifies steps by their kind in the machine** (attack630 A1, AttackPhantom). A member step is an input when
  the harness's recorded turn delivers a message from the member's inbox; a stand-in step is an input when the
  stand-in's machine says so (`_acceptsArguments`, false for a process step). Never from the deliveries a walk has
  already seen: a planted stand-in that turned a process step into an action passed P1 that way. A member's output
  counts when it is queued, never again when the environment drains it.
- **R12 P3 compares per state** (attack630 A3, AttackEnvGuard, AttackEnvGuard2). Every holder wall step must be a step
  the environment can take in the environment state it is in step with; a send label seen somewhere in the harness
  graph is not enough. A harness that can send `add` only once passed P3 that way.
- **R13 the pieces are checked to be the system's** (attack630 A5, AttackRoomCopy, tla/RoomCopy.tla). The holder copy
  `HWith<M>StandIn` is compared token for token with `H` under the renaming; the harness's member declaration and
  dropped cases with `H`'s. A copy whose wall holds 1 where `H`'s holds 2 held a claim `H` breaks.
- **R14 the harness's drain is unfair** (attack630 section 7, tla/Drain.tla). Output to the holder may find the mailbox
  full for ever (the holder's handler may need room elsewhere), so the harness takes outputs only while its own
  unfair switch is on. A weakly fair drain would be a fairness assumed of the holder, the circular rule of rounds.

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

- **Generator** (`split-gen`, Sources/SplitGenCore) applies R1 to R9 and R14 as described in "Pieces of one wall",
  each with a unit test (Tests/SplitGenTests: AttackRuleTests.swift, HarnessAndHolderTests.swift,
  StandInRuleTests.swift) and the deli golden. Limits: R3 splits `#when` guards only (an `if` over a kept and a dropped
  conjunct still becomes one whole choice, so a stand-in may trap where the real `M` cannot; replay catches it); R4's
  "something else under data reduction" does not arise (no data reduction); R6's bound is an upper bound. It refuses
  RedTeamReserve's wall (a typed request) and finds no wall in CatalogSS8.
- **Its output is what runs.** `Systems/<Name>/Split/` is split-gen's output for all 32 non-catalog, non-attack walls
  it splits, regenerated with R14: the harness's kept arms are `try #when(takingOutputs)`, switched by the harness's
  unfair input `switchTaking()`. A kept arm keeps the output waiting in the outbox (catalog finding H1 holds: only a
  case `H` drops is `break`). Two red-team side tests changed with it: RedTeamOutbox's and RedTeamQuiet's harnesses
  now stop first at `NoUnacceptedMessage` (a message waits behind an outbox the harness never empties), and the kit's
  sweep decides their claims.
- **Attack systems** (`Systems/Attack*`, from attack630's report, with their planted pieces): AttackPhantom (A1),
  AttackEnvGuard and AttackEnvGuard2 (A3), AttackRoom and AttackRoom2 (A2, which holds), and AttackRoomCopy (A5, new:
  split-gen's pieces with the holder copy's wall planted at capacity 1). Each kit test pins the premise that must fail.
- **Catalog systems keep their hand-written `Split/`,** and now run through the kit (`KitTests.swift`, compared with
  the full check). CatalogSL7 adds split-gen's stand-in and holder copies beside its hand-written harness (the copies
  of `FirstSender` and `SecondSender` once, for both hubs); CatalogSL5 has split-gen's pieces; CatalogSS8 (no wall)
  reports the full check's verdicts (`unsplitVerdicts`). The hand-written holder copies pass P0 (they are the holder
  up to comments); some hand-written stand-ins and harnesses fail P1 or P3 (RESULTS.md), and those claims go to the
  full check.
- **Kit** (`Sources/SplitCheckKit`) follows the claim-kind table, R10 and the result words, replays findings to the
  same claim on real states, and checks P0, P1 and P3 as below (R11 to R13). A side's *held* needs all three. A
  member-side *held* decided by the kit's sweep (the harness's own check stops at its first refused message) reports
  the sweep's states; the sweep stops at its limit inside a level. A test gives the kit the system's folder
  (`sourceDirectory`); the kit reads from it the claims that read `isIdle` or `pendingDeliveries`, the declarations P0
  compares and the harness's output arms.
- **What pieces decide now** (RESULTS.md, 54 kit tables, 296 claim rows): 72 claims are *held (by pieces)* (27 on the
  holder side, 17 on the member side, 28 `NoQueueOverfill` on both), 12 findings are replayed on the full system, and
  no split verdict differs from the full check's. The 65 non-catalog rows held by pieces before the fixes are held now
  too. P0, P1 and P3 hold for 34 of the 52 walls; where they fail, the claims go to the full check. Eventually claims,
  `NoUnacceptedMessage` and stopping still go to the full check.
- **Cost.** The split is not cheaper anywhere yet, and R14 made it dearer: the harness's switch doubles its states
  (BankVault: 11,200 harness states against 898 in full; ParkingLot: 22,400 against 376), and P1 and P3 now walk
  products with the environment's state (BankVault P1 50,008 edges, 13 s, where the full check takes 0.7 s). A harness
  that sends only what the derived promise allows would need state of its own, which P3 now accepts (it compares per
  environment state).

### Premise checks in the kit (ARGUMENT.md section 3; attack630 A1, A3, A5)

Each premise compares behaviour state by state (or, for P0, declarations token by token); none is inferred from
labels seen somewhere in a graph. Until they did, the kit said *held (by pieces)* wrongly for AttackPhantom and
AttackEnvGuard2; each attack system now pins the premise that must fail.

- **P0** (`checkPiecesAreTheSystems`, R13): read from the system's folder (`sourceDirectory`; `Split.gen/` is not
  read). The machines that ran are `<H>With<M>StandIn`, `<M>StandIn`, `<M>Harness` and `H` (their declaration
  names). Every model in `Split/` named `<X>With<M>StandIn` must be the author's `X` token for token (comments and
  spacing aside) with `M` renamed to `<M>StandIn` and each such `X` to its copy (a name after `.` stays): no capacity,
  guard, step or claim may differ. The harness must hold exactly one member, declared as `H` declares the wall (same
  attributes and value; `@Linked` reads as `@Linked(capacity: 1)`), have no process of its own, and drop exactly the
  output cases `H`'s handler drops (the gate's rule: an arm that is only `break`, names the case with no payload
  test, no `where`). `H` must give the wall's role to no other member (A2: two senders, CatalogSS4, CatalogSL7).
  Caught: AttackRoomCopy (copy capacity 1, `H`'s 2) and AttackRoom2 (the copy is named for a model that is not the
  holder).
- **P1** (`checkStandInCoversMember`, R11): walk the harness breadth first, carrying for each harness state the set of
  stand-in states (the stand-in model checked alone) that agree with it on the stand-in's fields under the wall's
  role. A harness step is an input of the member when its recorded turn delivers a message from the member's inbox;
  otherwise, if it changes a compared field or queues an output, it is the member's own step; otherwise it is the
  environment's (a stutter). A stand-in step is an input when the stand-in's machine says so (`_acceptsArguments` of
  an `ActorMachine`; a model with no input has none). The step is covered when some stand-in state in the set has a
  step of the same kind (the same message for an input), the same outputs and the same fields after. The member's
  outputs are those it queues (`queued`), never the environment's later drain of them; output cases the harness
  drops (read from its code, equal to `H`'s by P0) are left out of the stand-in's. The stand-in may take silent
  steps (not inputs, no output, no compared field change) at any time. A harness that holds `M` `@Owned` fails.
- **P3** (`checkEnvironmentCoversHolder`, R12): the environment is the harness without the member: its state is the
  harness's fields outside the wall's role (`takingOutputs` for the generated harness, `tookOutput` or `sentOnce` for
  hand-written ones). From the harness graph the kit reads, per environment state, its sends (its inputs only) with
  the inbox's length before, its drains, and its own steps that touch no wall, each with the environment state after.
  It then walks the holder side carrying the set of environment states each holder state can be in step with
  (closed under the environment's own steps). A holder send is covered from an environment state that sends the
  same messages from the same inbox length; a drain from one that takes the same output or, when the harness's arm
  for that case is the same code for every payload (no payload test, no `where`, does not read the output), any
  output of a case with the same arm code (the stand-in may give an output the real member never gives:
  RedTeamReachable). An arm that is only `try #when(x)` (the generated `try #when(takingOutputs)`) is read exactly:
  the drain is enabled in the environment states where the harness's field `x` is true and changes none. A send from a holder step that is not one of its inputs is uncovered. Enabledness of an
  environment step depends only on its own fields and the inbox's room: P0 checks the harness has no process and no
  other member, and the quiet rule waits for neither a linked member's steps nor its deliveries.
- P1 and P3 are sound for invariants and step claims by induction on run length, **together**, and both rest on P0
  (believed, not machine-checked): P1 walks the member only under the harness's environment, so it says nothing about
  a member state the holder reaches and the environment does not; P3 closes that. Each side's *held* needs P0, P1
  and P3 (and the holder side the door promise, R10; the member side the derived promise, the holder side's
  `NoUnacceptedMessage`). A failed premise sends that side's claims to the full check. None covers stuck, stopping,
  refusals or eventually claims, which never go by pieces.
- The generated harness sends anything, so its own `#check` usually stops at the first refused message
  (`NoUnacceptedMessage`) and the member's invariants are decided by the kit's sweep of the harness (RESULTS.md gives
  both sizes).

### When the full check stops at its first finding

`#check` stops at its first finding and leaves every other claim *undetermined*, so a full check of a buggy variant
decides one claim. For the verdict table the kit then walks the same machine's `successors()` and evaluates the
machine's own invariants and stopping rule in every reachable state (`sweepInvariants`), and says so in the row
(*full (kit sweep)*). It does the same for a piece that stopped early. It decides no eventually claim, and is not
used for a machine with constraints or assumptions. The library has no way to ask `#check` to go on past a finding;
a `claims:` list per claim needs a key path written in the test for each claim.

### What rounds need from the library

Rounds (above) are not built. Each needs something the library does not offer an outside caller:

1. Check a piece with a chosen subset of its fair steps (round 0: none of the stand-in's or the open wall's; round k:
   those proved earlier). `#check(_:fairness:)` takes only a `@Fairness` group the author declared
   (`Sources/Testing/ModelCheck.swift`, `fairness:`); the per-step conditions exist
   (`StateMachine.fairnessConditions()` and `_search(…, fairness:, …)` in
   `Sources/SwiftTLA/Checker/ReachabilityGraph.swift`) but only as underscored entry points with no report.
2. State an obligation the author did not write: "the real member's behaviour satisfies the stand-in's fairness for
   step X, read through the mapping". `temporalProperties(checking:)` and `ModelChecks` select only the model's own
   claims by `Property`; there is no way to check a `TemporalCondition` built by the caller.
3. Read the stand-in's step X as enabled on the member's states: that needs a stand-in machine in the state that
   matches a member state. Machines are only built from starting states (`initialMachines()`) or a formal JSON
   starting state (`selectedInitialMachine(from:)`), with no process position, so the kit cannot ask "is X enabled
   here" of an arbitrary matching state without walking the stand-in's whole graph.
4. The same WF/SF words as the full check, by step name: `MachineFairnessCondition.name` gives the name, but the
   stand-in's and the member's step names are only matched by printed text today.

## Replay and fallback (SplitCheckKit)

- A safety finding in a piece: take the shortest run in that piece (own breadth-first search over the generated
  machine's `successors()`), project each state to the fields that piece shares with the full system
  (`describeFieldsForReport` names), and search the full system for a run with the same sequence of projected
  states (stuttering allowed) that **ends in a state where the full system's own claim fails** (`ReplayGoal.breaks`,
  judged by the full machine's `violatedInvariants`). Found: report it as real, with that run. Not found, or the
  replay's limit: check the claim in full. A visible run alone is never enough (catalog SS5; test
  `Systems/ReplaySameVisibleRun`).
- `@Reachable`: *reached* on a piece is replayed the same way to a state where the full system's claim is true
  (`ReplayGoal.reaches`); *not reached* on a piece always goes to the full check. Compared by `report.claims`: the
  outcome is `.held` either way.
- A piece that could not be generated (a refused wall) or a liveness finding: check in full. A full check that ends
  at its state limit, or stops at another finding first, leaves the claim *undecided*, with the reason.
- Projection, from real `describeFieldsForReport` output: a model's own fields are named `role.self.x` only when it
  has members of its own, so the real kitchen's `kitchen.self.rail` is the stand-in's `kitchen.rail`. Names are
  compared without their `self` parts (`fieldPath`), and the projection is the paths both sides have (holder:
  `counter.rack`, `counter.toGoWindow`, `kitchen.rail`, `kitchen.grill`, `kitchen.inputs waiting`,
  `kitchen.outputs waiting`; member: every `kitchen.*` field including the van's). Values print without type names,
  so the stand-in's `Slip(number: one, item: blt)` already equals the kitchen's; values naming a stand-in type are
  renamed anyway (`standInRenaming`). The replay must also end where the full system's own claim fails, so a found
  run is a counterexample of the full system, not only of the projection.
- Every report row says where the claim was decided: *pieces (holder side)*, *pieces (member side)*, *pieces (both
  sides)*, *replayed*, *full* or *undecided*; a claim decided by pieces says *held (by pieces)*.

## Comparison

Every system also runs a full `#check` when it finishes within the limit, and the test fails if any split verdict
differs from the full one. Planted bugs: each system has variants that must be found, by the split or by the
fallback, and variants that must hold.
