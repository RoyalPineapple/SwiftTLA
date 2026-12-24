# Regression catalog status (soundness round 2)

Status of each row of `soundness/round2-cost/CATALOG.md` (33 cases) against this prototype, 24 Dec 2026, branch
`split-redteam`. Each split row is ported to a small SwiftTLA system under `Systems/Catalog<Id>/`, with pieces written by
hand under `Split/` by DESIGN.md's current rules. Every check below was run (`swift test --filter SystemCatalog<Id>.`).
The tests pin each verdict.

**Update (kit tests).** Every catalog system now has a `KitTests.swift` that runs the kit (`SplitCheck`, or
`unsplitVerdicts` for SS8) and compares each verdict with the full check; RESULTS.md has the rows. The *Rules report*
and *Kit today* columns below are the earlier hand-worked verdicts and the earlier kit, kept for history. The kit's
rows agree with the full check on every catalog row; SS4 and SL7 now go to the full check by P0 (two senders, A2).

**Columns.**
- *Full* and *Holder side* / *Member side*: what `#check` said, with distinct states. *keys* means the check used linked
  classes and gave no state count.
- *Rules report*: what DESIGN.md's rules (R1 to R10, the claim-kind table, "Not split at all") make the split say, worked
  out by hand. The kit does not apply these rules yet (DESIGN.md, "What the prototype code does today").
- *Status*: PASS if the rules report matches the catalog's "Fixed product must" column, FAIL if not, CAN'T RUN with the
  reason. PASS\* means the row passes with a caveat given in the notes.
- *Kit today*: what `SplitCheck.verdicts` (the code on this branch) would report from the same pieces.

**Counts.** Of the 20 split rows: **15 PASS** (3 of them PASS\*), **0 FAIL**, **5 CAN'T RUN**. The 13 runtime and
random-run rows are not about checking by pieces and are out of scope here. The kit's code today fails 3 of the rows
that the rules pass (SS1, SL1, SL2). It does not apply the claim-kind table.

## Split check, safety

| Id | Ported | Full | Holder side | Member side | Rules report | Status | Kit today |
|---|---|---|---|---|---|---|---|
| SS1 | `CatalogSS1` | **stopped**, 7 states (trace 7) | held, 9 | held, 36 | Stopping goes to the full check: **stopped** | PASS | FAIL: pieces say NoUnacceptedMessage and NoQueueOverfill held; the full system's `stopped` outcome is not a claim, so the kit never reports it |
| SS2 | no | — | — | — | — | CAN'T RUN: the claim reads `B.isIdle`. The gate refuses `isIdle` in a claim (finding L1) | — |
| SS3 | no | — | — | — | — | CAN'T RUN: the claim needs a deep `isIdle` (it includes the van's wires). The gate refuses `isIdle` (L1). `pendingDeliveries` lists only the holder's own wires (RedTeamPending), so it can only write the DEEP=FALSE control, which holds | — |
| SS4 | `CatalogSS4` | onlyFalse **violated**, 14 (trace 6) | onlyFalse violated, 14; kit replay **found** it in the full system (6 states searched) | held, 48 | The wall has two senders (A2), so the full check decides: **violated** | PASS | PASS (holder finding replayed) |
| SS5 | `CatalogSS5` | **held** (8 keys) | sentTwiceTakenOnce violated, 14 (trace 7); kit replay **not found** (5 states searched) | held (8 keys) | Holder finding not replayed, so the full check decides: **held** | PASS | PASS |
| SS6 | `CatalogSS6` | answersMatch **held**, 8 | derivedPromise violated, 6; answersMatch undetermined in that check; **held** when checked alone (`claims: \.answersMatch`, 8 keys) | held, 36 | R10: the broken derived promise is not a finding. It voids the member side, which has no claims. answersMatch: **held** | PASS | PASS (derivedPromise is "not decided" because the full system has no such claim; answersMatch goes to full: held) |
| SS7 | no | — | — | — | — | **PASS**: the gate refuses the hash-order read: ``error: `.first` on set(enum(Filling)) is not in the subset.`` (first test fails to build, then the folder was removed; source in the notes) | — |
| SS8 | `CatalogSS8` (one model, no wall) | 3 fillings: atMostTwoKinds **violated**, 61 (trace 4). 2 fillings: held, 42, **no swaps used** | — | — | The check covers the enum as declared and never claims other menus | PASS | n/a |
| SS9 | no | — | — | — | — | CAN'T RUN: the P1 premise check (stand-in covers member) is not built (DESIGN.md P1, "Planned"). The deli wall is not split under the current rules anyway: the kitchen holds its own link, the van | — |
| SS10 | no | — | — | — | — | CAN'T RUN: the P3 premise check (environment covers holder) is not built (DESIGN.md P3, "Planned") | — |
| SS11 | `CatalogSS11` (kitchen waits for its van) | NoUnacceptedMessage **violated**, 3 (trace 4) | violated, 5 | violated, 3 | Refusals go to the full check, and the wall is nested (the kitchen holds the van): **violated** | PASS | PASS (holder finding replayed) |

## Split check, eventually

| Id | Ported | Full | Holder side | Member side | Rules report | Status | Kit today |
|---|---|---|---|---|---|---|---|
| SL1 | `CatalogSL1` | **stopped**, 1 state; every claim undetermined | eventuallySent violated, 5 | peer.eventuallySent violated, 8 | Eventually claims and stops go to the full check: **stopped** | PASS\* | FAIL: the stop is lost (NoUnacceptedMessage held on both sides; eventuallySent goes to full, which says undetermined) |
| SL2 | `CatalogSL2` | middle.NoUnacceptedMessage **violated**, 2 (trace 3); bothLeft undetermined | bothLeft **held**, 5 (= the catalog's A_O1, 5) | middle.NoUnacceptedMessage violated, 2 | Nested wall, eventually claim and refusal all go to the full check: **finding** (a refusal) | PASS\* | FAIL: the holder side's `bothLeft held` is taken as decided (`holderLivenessInFull` is false by default): a false *held* |
| SL3 | `CatalogSL3` (Cap 2, weak) | inputLeadsToIdle **violated**, 3 (trace 4) | violated, 22 | held, 126 | Full check: **violated** | PASS | PASS (liveness finding goes to full) |
| SL4 | no | — | — | — | — | CAN'T RUN: the TLA+ needs a second port between the same two models ("bye" on its own mailbox). A SwiftTLA link has one inbox and one outbox | — |
| SL5 | `CatalogSL5` (full only) | **stopped**, 1 state; claims undetermined | — | — | Ring and nested links: not split at all, so the full check decides: **stopped** | PASS\* | n/a (no pieces) |
| SL6 | via `CatalogSL5` | (= SL5) | — | — | — | PASS: a piece with an open wall needs several walls. The prototype splits one wall and sends the rest to the full check, which reports SL5's stop | — |
| SL7 | `CatalogSL7` | weak: first.eventuallyAcked **violated**, 10 (trace 4). Strong: **held**, 10 | (the receiver has nothing private, so the stand-in is the receiver and the holder side is the full system) | held, 18 | Two senders (A2), so the full check decides: weak **violated**, strong **held** | PASS | n/a |
| SL8 | `CatalogSL8` | eventuallySent **held**, 6 | eventuallySent violated, 5 (false alarm: R4 makes the stand-in's freed send unfair) | held, 8 | Eventually claims go to full: **held** | PASS | PASS (liveness finding goes to full) |
| SL9 | `CatalogSL9` | everyOrderAnswered **held**, 24 | held, 12 | held, 24 | Eventually claims go to full: **held** | PASS | PASS on the verdict. The kit takes the holder side's *held*, which assumed the stand-in's fair delivery: the circular argument that the rounds rule forbids |

## Runtime links and random runs

RT1 to RT6 (PR 595 linked actors against the composer) and RR1 to RR7 (random runs) are not about checking by pieces.
They are not ported here: out of scope.

| Id | Status |
|---|---|
| RT1, RT2, RT3, RT4, RT5, RT6 | out of scope (runtime against composer) |
| RR1, RR2, RR3, RR4, RR5, RR6, RR7 | out of scope (random walks) |

## Notes per row

- **SS1.** SwiftTLA refuses a `send` from a process step of a model with members (finding L2). So the client's four
  process turns became two fair actions: the waits merged into the next send's guard. The worker keeps its process.
  Stand-in: `slots` dropped; R3 keeps `pending != 0`; R4 marks both steps `@Unfair`. The member side reaches the
  catalog's sideB count exactly (36) once the harness keeps outputs (rule finding H1).
- **SS4.** SwiftTLA can give a linked member a second sender in one way only: an owned member of the holder bound to the
  same role (`Writer(register: \Self.$register)`). DESIGN.md piece 2 copies every model in `H` that names `M`, so the
  holder side contains the writer and finds the bug. The catalog's naive piece (writer absent) cannot be produced.
- **SS5.** A SwiftTLA claim cannot read a linked member's state, so the TLA+ claim `aSent = 2 => taken <= 1` cannot be
  written on the shop's side. The store reports `taken` in its ack, which keeps `taken` in the stand-in as the TLA+ did.
  The shop's claim reads what it heard. The replay projection includes `heardTaken` and the message payloads. So the
  "same visible run" of the catalog is not even a projected match here (`visible-run replay notFound`).
- **SS6.** D is stated on the stand-in as an invariant (`promiseBroken` set at delivery; the TLA+ judges it at send,
  which SwiftTLA cannot read from the client). Kept field: `held`, because D compares against it. In the same check the
  broken D ends the search and leaves answersMatch undetermined. The kit must check D apart from H's claims.
- **SS7.** Source tried (removed because it does not build):
  `@Action mutating func cook() throws { try #when(!rail.isEmpty && firstCooked == .none); let filling = rail.first!; … }`
  with `rail: Set<Filling>`. The gate's refusal is the fix the catalog asks for.
- **SS8.** The two-filling grill used no swaps (`swappedSearches` nil, `swapsUnavailable` nil), so SwiftTLA gave no
  "any menu" answer to correct. The prototype has no data reduction (A4 is not exercised).
- **SS11.** The catalog row is the C++ twin of the deli. The port is a small kitchen that refuses `accept` while its
  van is called. R1 keeps `vanCalled`, so the stand-in refuses too, and all three checks find the refusal.
- **SL1, SL5 (PASS\*).** The catalog asks for the finding EvA *and* the stop. SwiftTLA reports the stop. Its check ends
  there, and every claim, EvA included, is undetermined (TLC with `-deadlock` treats the stop as stuttering forever,
  which breaks EvA). The result is never *held*, and the stop is the finding.
- **SL2 (PASS\*).** In the TLA+, C's door waits on its guard. In SwiftTLA a `#when` in the receiving action is a refusal.
  So the full finding is `NoUnacceptedMessage`, and ClaimA (`bothLeft`) is undetermined, not violated. This is
  DESIGN.md's open assumption A1. The middle's sink has no outputs, so the stand-in drops it and its send (catalog
  piece A_O1). The holder side holds with 5 states, as in the catalog.
- **SL3.** The pinger's process turns became fair actions (L2). The TLA+ starts with the ping in flight; the port sends
  it in a first step. The holder side is violated (the catalog's pieces held). R4 makes the stand-in's freed `stop`
  unfair, and `if !stopped` became a free choice, so the stand-in may answer pings forever.
- **SL5.** SwiftTLA has no ring of inboxes, because links form a tree. 2's "go" to 0 travels as 2's output to 1, which
  passes it on as its own output. Node 1 receives and forwards in one action (L2). The waits still form a ring: nobody
  sends.
- **SL7.** The senders' turns are fair actions of the hub (weak, or `@Fair(.strong)`), calling the owned senders (L2).
- **SL9.** "Answers keep coming" (`[]<><<Answer>>`) is written with the harness's parity trick.

## State counts against TLC (catalog and attack-liveness RESULTS.txt; TLC was not re-run here)

| Row | SwiftTLA | TLC | Same shape? |
|---|---|---|---|
| SS1 full | 7 (trace 7) | 8 (trace 8) | Differs by the client's wait turn, which merged into the next send (L2) |
| SS1 holder | 9 | sideA 11 | Same reason as above |
| SS1 member | 36 | sideB 36 | **Match.** It was 18 with an all-`break` output handler (H1) |
| SS4 full | 14 (trace 6) | 16 (trace 6) | Both stop at the first violation; the reader's state is a count and a flag, not TLA+'s pc and set |
| SS5 full | 8 linked-class keys | 11 | Not comparable: reduced search |
| SS6 full | 8 | 8 | **Match** |
| SS8 three | 61 (trace 4) | 47 (trace 4) | Both stop at the first violation; the count depends on search order |
| SS8 two | 42, no swaps | 23 with swaps | SwiftTLA did not swap |
| SL1 full | 1 | 1 | **Match** |
| SL2 full | 2 (trace 3) | 4 (trace 5) | The refusal ends the search where TLA+'s door waits (A1) |
| SL2 holder | 5 | A_O1 5 | **Match** |
| SL3 full | 3 | 2 | One extra state: the port sends the first ping in a step |
| SL5 full | 1 | 1 | **Match** |
| SL7 full | 10 / 10 | 11 / 11 | Acks to both senders share the receiver's one outbox; the TLA+ has a mailbox per copy |
| SL8 full | 6 | 6 | **Match** |
| SL9 full | 24 | 12 (Max=2) | The claim's parity bit doubles the states |

## Findings

### Library (top-level `Sources/`, not edited)

- **L1. The gate refuses `isIdle` in a claim, but the docs allow it.** `Documentation/CheckingMachinesTogether.md`
  ("What waits, and idle") says a model with linked members reads `isIdle` in its claims. The compiler front end
  knows the name (`WiredSystemSyntax.observedNames`). `GateCore/ExprReader.swift` accepts only `pendingDeliveries`.
  Minimal repro (recorded on this branch in `Systems/RedTeamQuiet/Quiet.swift`, not re-run here):
  `@TLAModel struct Caller { @Linked var echo = Echo(); @Invariant var neverIdle: Bool { !isIdle } }` → gate:
  "`isIdle` is not a property, parameter or `let` of this model." This blocks catalog rows SS2 and SS3.
- **L2. A process of a model with members cannot send to them.** Minimal repro:
  `@TLAModel struct S { @Linked var r: Receiver; @Process private static func run() async throws { try await send() }; @Step private mutating func send() throws { try $r.send(.request(from: 1)) } }`
  → "The process step 'send' uses a member of 'S'. A process of a model with members cannot reach them yet: send from
  an @Action or an @Outputs method." The same error comes for a top-level model (`@Linked var worker = Worker()`). It
  is followed by many unrelated errors from the failed expansion (`cannot find type '_receiver' in scope`,
  `Hub._SwiftTLASystem.Action does not conform to Hashable`, `an enum with no cases cannot declare a raw type`). Every
  holder process in the catalog (SS1, SL1, SL2, SL3, SL5, SL7, SL8) had to become fair actions. This changes the TLC
  shapes slightly (see SS1, SL3).
- **L3 (behaviour, not a bug). A check ends at its first finding, and the other claims are then undetermined.** This
  happens at a stop (SL1, SL5: every eventually claim is undetermined) and at a failed invariant (SS6: answersMatch is
  undetermined next to the failed derived promise). The kit must check a derived promise and the holder's own claims
  in separate checks (`claims:`). It must also take a `stopped` outcome as a finding, not as "no claim failed".

### Rules and kit (this prototype)

- **H1. A harness output handler whose cases only `break` drops the outputs at the member.** They never wait in the
  outbox, so the harness never shows the member's output steps waiting for room. R6 asks for the environment to drain
  outputs late. SS1's member side reached 18 states instead of TLC's 36. With a handler that flips a bit
  (`tookOutput`), it reaches exactly 36. Every `Catalog*` harness flips a bit. DESIGN.md's harness text ("an empty
  handler") and the existing harnesses with empty handlers (for example `HarnessAfterRefusal/*`, `*/Split/*Harness.swift`)
  drop outputs in the same way.
- **K1. The kit does not apply the claim-kind table.** Rows SS1, SL1 and SL2 fail through the kit's code today:
  - It ignores a `stopped` outcome of the full check, so SS1 and SL1 lose the stop.
  - It accepts a holder side's *held* for an eventually claim unless `holderLivenessInFull` is set. SL2 gets a false
    *held* this way. SL9 gets the right verdict for the circular reason.

  Fix: implement the claim-kind table. Send stopping, stuck, refusals, `isIdle` readers and eventually claims to the
  full check, and report a full-check `stopped` as a finding.
- **R4 works as intended on SL3 and SL8.** The stand-in's freed steps are `@Unfair`, so holder sides now fail
  eventually claims that the catalog's G1 pieces held (SL3). They also raise SL8's G2 false alarm. Both go to the full
  check, which gives the right verdict.
