# SplitCheck results: every system through the kit

Run on 24 Dec 2026 in a shared Linux container (4 cores, load average 100 to 170 from other agents' builds), release
build. Seconds are wall-clock under that load: compare them with each other, not with other machines. Each system's
`KitTests.swift` (`kitVerdicts`) checks the holder's piece, the member's piece and the full system with `#check`,
runs P1 and P3, replays every piece finding on the full system, and prints the table below. The test fails on a
mismatch. Rules: DESIGN.md ("Soundness", "Claim kinds", "Premise checks in the kit", "Replay and fallback").

**The pieces in `Systems/*/Split/` were written by hand by the OLD rules** (before the attacks; the generator is
being updated elsewhere and was not waited for). In particular every harness holds its member `@Owned`, which R5
forbids. The column *Old-rule piece* says how a row rests on such a piece:
- `verdict`: the verdict is the piece's *held (by pieces)* (no row this time);
- `trace`: the run came from the piece, but the verdict is the replay on the full system, which stands alone;
- `route`: what the piece said (a finding replay could not confirm, an undetermined claim, a *held* voided by a
  failed premise) sent the claim to the full check; the verdict is the full system's.

`HarnessAfterRefusal` (alternative harnesses, no wall of its own) and `RedTeamLibrary` (library attacks, no split)
are not walls and have no row. `ReplaySameVisibleRun` is the replay test for catalog SS5 (below).

## Summary

| | Rows |
| --- | ---: |
| Claim rows (32 system variants, one wall each) | 214 |
| held (by pieces) | **0** |
| replayed (a piece finding confirmed on real states of the full system) | 6 |
| full (the full check's own verdict) | 120 |
| full (kit sweep): the full check stopped at another finding first, the kit walked every full state | 66 |
| undecided | 22 |
| mismatch with the full system | **0** |

- **No claim is held by pieces.** P3 fails for every old-rule harness (`@Owned`, R5), and the cheap P1 needs P3 to
  say anything about the member under the real holder, so both sides are void everywhere. 94 rows were *held* on
  the pieces and voided this way. Of those, 89 are held in full, 3 undecided, and **2 are violated in full**:
  `RedTeamOutbox` `bell.announcedBeforeSecondPress` and `ThermostatBugEagerVent` `furnace.warmthInRange`, both held
  on the `@Owned` harness (the attacks R5 is for). Under the old kit those two were false *held*.
- **Replay** confirmed 6 findings (BankVaultBugTellerGuard `waitingOrServed`, ParkingLotBugGateForgets
  `askingIsNotInside`, ParkingLotBugWrongCar `answersOnlyForAskers`, RedTeamQuiet `neverHearsPong`,
  SmallDeliStaleCounter `rightSandwich`, ThermostatBugFanStaysOn `fanOnlyWhileRunning`), each ending in a state
  where the full system's own claim fails. 10 other invariant findings on a piece did not replay and went to the
  full check: 6 are false (held in full: SmallDeliFirstOrder `firstOrderIsTaken`, BankVaultHoldsFirstAlwaysPaid
  `firstAnswerIsPaid`, ParkingLotHoldsNeverOverfull `neverMoreCarsThanBays`, LibraryDeskHoldsOneReaderPerBook
  `oneReaderPerBook`, RedTeamProcessBranch `neverLit`, RedTeamReserve `buyer.notBoth`), and 4 are real bugs that
  the full system reaches by a different run than the piece's (BankVaultBugShortPay `rightAmount`,
  ThermostatBugPilotLight `runningAtTheAskedLevel`, LibraryDeskBugDoubleLend and LibraryDeskBugForgetHold
  `noMixUps`); the full check (or sweep) reports them violated.
- **`@Reachable`** (RedTeamReachable): both pieces say *reached*; neither witness replays on the full system, so both
  go to the full check, which says *not reached*. The report's outcome is `.held` in all three checks; the kit reads
  `report.claims`.
- **Never by pieces:** every `NoUnacceptedMessage` (and `role.NoUnacceptedMessage`), stopping, and RedTeamPending's
  `atMostOneInFlight` (reads `pendingDeliveries`) went to the full check.
- **Undecided (22):** 17 eventually claims of variants whose full check stopped at a safety finding (or at a stop)
  first: the kit sweep decides only invariants and stopping. The other 5 are ThermostatBugEagerVent's, whose full
  system is unbounded once its planted bug lets warmth go below zero: the sweep stopped at 1,000,000 states (168 s),
  so its other invariants and stopping stay undecided.

## Premise checks: cost

P1 is edge inclusion over the harness's graph against the stand-in model alone (pairs of a harness state and the
stand-in states that match it). P3 is edge inclusion of the holder side's wall steps (sends with the inbox's length,
drains) in the harness environment's steps. *Holder piece / Harness / Full states* are what `#check` reported (a
check that stopped at a finding reports the states it reached by then).

| System | Holder piece states | Harness states | Full states | P1 | P1 edges | P1 product states | P1 s | P3 | P3 edges | P3 states | P3 s |
| --- | ---: | ---: | ---: | --- | ---: | ---: | ---: | --- | ---: | ---: | ---: |
| BankVault | 288 | 130 | 898 | held | 552 | 347 | 0.07 | FAILED (144 uncovered) | 756 | 418 | 0.15 |
| BankVaultBugShortPay | 79 | 130 | 713 | held | 552 | 347 | 0.06 | FAILED (182 uncovered) | 932 | 481 | 0.17 |
| BankVaultBugTellerGuard | 116 | 130 | 85 | held | 552 | 347 | 0.08 | FAILED (6912 uncovered) | 53424 | 12226 | 8.06 |
| BankVaultHoldsFirstAlwaysPaid | 53 | 130 | 898 | held | 552 | 347 | 0.06 | FAILED (480 uncovered) | 2304 | 1028 | 0.41 |
| LibraryDesk | 444 | 65 | 284 | held | 4816 | 3681 | 1.41 | FAILED (288 uncovered) | 1036 | 2488 | 0.94 |
| LibraryDeskBugDoubleLend | 324 | 65 | 318 | held | 10668 | 8677 | 2.79 | FAILED (3640 uncovered) | 12284 | 8712 | 3.99 |
| LibraryDeskBugForgetHold | 64 | 65 | 100 | held | 4816 | 3681 | 1.44 | FAILED (18796 uncovered) | 50376 | 23040 | 12.39 |
| LibraryDeskHoldsOneReaderPerBook | 176 | 65 | 284 | held | 4816 | 3681 | 1.56 | FAILED (288 uncovered) | 1036 | 2488 | 0.99 |
| ParkingLot | 230 | 16 | 376 | held | 1344 | 974 | 0.20 | FAILED (132 uncovered) | 528 | 604 | 0.17 |
| ParkingLotBugGateForgets | 378 | 16 | 410 | held | 1344 | 974 | 0.20 | FAILED (198 uncovered) | 792 | 752 | 0.20 |
| ParkingLotBugGhostDeparture | 230 | 16 | 4 | held | 1344 | 974 | 0.18 | FAILED (132 uncovered) | 594 | 604 | 0.17 |
| ParkingLotBugWrongCar | 136 | 16 | 195 | held | 1344 | 974 | 0.19 | FAILED (618 uncovered) | 2145 | 1375 | 0.38 |
| ParkingLotHoldsNeverOverfull | 230 | 16 | 376 | held | 1344 | 974 | 0.21 | FAILED (132 uncovered) | 528 | 604 | 0.16 |
| RedTeamChoice | 5 | 2 | 1 | held | 1 | 2 | 0.01 | FAILED (2 uncovered) | 5 | 7 | 0.00 |
| RedTeamNested | 8 | 16 | 5 | held | 44 | 20 | 0.02 | FAILED (3 uncovered) | 8 | 24 | 0.01 |
| RedTeamOutbox | 35 | 8 | 6 | held | 7 | 8 | 0.01 | FAILED (17 uncovered) | 54 | 43 | 0.01 |
| RedTeamPending | 5 | 12 | 9 | held | 18 | 12 | 0.01 | FAILED (0 uncovered) | 4 | 17 | 0.01 |
| RedTeamProcessBranch | 5 | 3 | 3 | held | 4 | 4 | 0.01 | FAILED (8 uncovered) | 30 | 19 | 0.00 |
| RedTeamQuiet | 3 | 4 | 3 | held | 6 | 6 | 0.01 | FAILED (1 uncovered) | 7 | 8 | 0.00 |
| RedTeamReachable | 5 | 8 | 3 | held | 8 | 8 | 0.01 | FAILED (1 uncovered) | 4 | 13 | 0.00 |
| RedTeamRefusal | 3 | 3 | 1 | held | 2 | 3 | 0.01 | FAILED (0 uncovered) | 2 | 6 | 0.00 |
| RedTeamReserve | 16 | - | 8 | FAILED (no harness) | 0 | 0 | 0.00 | FAILED (0 uncovered) | 0 | 0 | 0.00 |
| RedTeamStuckChoice | 12 | 4 | 2 | held | 4 | 4 | 0.01 | FAILED (6 uncovered) | 24 | 16 | 0.00 |
| SmallDeli | 5318 | 10684 | 137843 | held | 108852 | 39451 | 30.29 | FAILED (4452 uncovered) | 14124 | 16002 | 20.86 |
| SmallDeliFirstOrder | 10783 | 10684 | 137927 | held | 108852 | 39451 | 28.97 | FAILED (9044 uncovered) | 28646 | 21467 | 22.37 |
| SmallDeliStaleCounter | 346 | 10684 | 175 | held | 108852 | 39451 | 27.71 | FAILED (6264 uncovered) | 22782 | 18702 | 20.76 |
| Thermostat | 124 | 15 | 50 | held | 102 | 87 | 0.05 | FAILED (88 uncovered) | 492 | 204 | 0.07 |
| ThermostatBugCancelStuck | 252 | 15 | 15 | held | 102 | 87 | 0.05 | FAILED (192 uncovered) | 1044 | 332 | 0.11 |
| ThermostatBugEagerVent | 252 | 15 | 9 | held | 98 | 83 | 0.04 | FAILED (192 uncovered) | 1060 | 328 | 0.12 |
| ThermostatBugFanStaysOn | 21 | 15 | 10 | held | 102 | 87 | 0.05 | FAILED (102 uncovered) | 566 | 223 | 0.07 |
| ThermostatBugPilotLight | 25 | 15 | 29 | held | 102 | 87 | 0.05 | FAILED (144 uncovered) | 828 | 291 | 0.10 |
| ThermostatHoldsCancelEarly | 252 | 15 | 108 | held | 102 | 87 | 0.05 | FAILED (192 uncovered) | 1060 | 332 | 0.12 |

- **SmallDeli:** P1 held over 108,852 harness edges, 39,451 pairs, 28 to 30 s here; P3 20 to 22 s (16,002 to 21,467
  states, holder graph plus harness graph). The full check is 137,843 states, 345 to 370 s here. ARGUMENT.md measured
  ~0.2 s for both on the TLC twin; the kit's cost is in printing every state's fields (`describeFieldsForReport`)
  and recording every step's turn, not in the search.
- **Systems/**: P1 and P3 each take under 0.3 s except LibraryDesk variants (P1 1.5 to 2.8 s, P3 up to 12 s) and
  BankVaultBugTellerGuard (P3 8 s, 53,424 holder edges: the holder graph is walked in full even though the holder's
  `#check` stopped at 116 states).
- **P1 failed** only where it must: RedTeamReserve has no harness. With the planted stand-in that always says sorry
  (`Systems/SmallDeli/BadStandIns.swift`, test `standInThatAlwaysSaysSorryFailsP1`), P1 fails at the first deliveries:
  42 uncovered edges of the 84 it walked before every path was cut (0.14 s), for example `deliver [input
  accept(number: one, item: blt), outputs ["taken(number: one)"]]`. The real stand-in passes the same check.
- **P3 failed** everywhere except RedTeamPending and RedTeamRefusal, whose holders never take an output; those two
  fail anyway because the harness is `@Owned`. Every uncovered edge is a drain (the holder taking an output from the
  member's outbox later than the member gave it); every holder send was covered (no batches in these systems).

## Replay must break the claim on real states (catalog SS5)

`Systems/ReplaySameVisibleRun` models soundness/attack-safety/models/a4/Replay.tla in SwiftTLA (`Sender` and
`Taker`, plus a piece whose taker takes from a free choice). The piece breaks `taker.sentTwiceTakenOnce` in 6 states.
Replayed onto what the sender's side sees (its fields and the wall's queues), the visible run is found in the full
system; with the goal "the full system's claim fails at the end" it is not found (6 states searched), and the full
check holds the claim. The kit's replay always uses that goal (`ReplayGoal.breaks`, `.reaches` for `@Reachable`).

## Every claim

The *Full* column is the full `#check`'s verdict, or the kit sweep's (marked *(sweep)*) where the full check stopped
at another finding first. *States* and *Seconds* are those of the search that decided the row.

| System | Claim | Decided | Verdict | States | Seconds | Full | Mismatch | Old-rule piece | Note |
| --- | --- | --- | --- | ---: | ---: | --- | --- | --- | --- |
| BankVault | NoQueueOverfill | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVault | NoUnacceptedMessage | full | held | 898 | 0.35 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| BankVault | everyCustomerLeaves | full | held | 898 | 0.35 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| BankVault | rightAmount | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVault | vault.everySlipIsAnswered | full | held | 898 | 0.35 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| BankVault | vault.notesNeverNegative | full | held | 898 | 0.35 | held |  | route | held on the pieces, but member side: P3 failed |
| BankVault | waitingOrServed | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVault | stopping (built in) | full | held | 898 | 0.35 | held |  |  | never by pieces (catalog S1) |
| BankVaultBugShortPay | NoQueueOverfill | full (kit sweep) | held | 903 | 0.18 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated rightAmount, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugShortPay | NoUnacceptedMessage | full (kit sweep) | held | 903 | 0.18 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated rightAmount, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugShortPay | everyCustomerLeaves | undecided | undecided | 713 | 0.18 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated rightAmount, and it stops at its first finding) |
| BankVaultBugShortPay | rightAmount | full | violated | 713 | 0.18 | violated |  | route | TellerWithVaultStandIn finding: replay found no run of the full system that ends where its claim does (3 states) |
| BankVaultBugShortPay | vault.everySlipIsAnswered | undecided | undecided | 713 | 0.18 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated rightAmount, and it stops at its first finding) |
| BankVaultBugShortPay | vault.notesNeverNegative | full (kit sweep) | held | 903 | 0.18 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated rightAmount, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugShortPay | waitingOrServed | full (kit sweep) | held | 903 | 0.18 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated rightAmount, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugShortPay | stopping (built in) | full (kit sweep) | held | 903 | 0.18 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated rightAmount, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugTellerGuard | NoQueueOverfill | full (kit sweep) | held | 5131 | 1.13 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated waitingOrServed, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugTellerGuard | NoUnacceptedMessage | full (kit sweep) | held | 5131 | 1.13 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated waitingOrServed, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugTellerGuard | everyCustomerLeaves | undecided | undecided | 85 | 0.05 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated waitingOrServed, and it stops at its first finding) |
| BankVaultBugTellerGuard | rightAmount | full (kit sweep) | held | 5131 | 1.13 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated waitingOrServed, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugTellerGuard | vault.everySlipIsAnswered | undecided | undecided | 85 | 0.05 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated waitingOrServed, and it stops at its first finding) |
| BankVaultBugTellerGuard | vault.notesNeverNegative | full (kit sweep) | held | 5131 | 1.13 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated waitingOrServed, and it stops at its first finding, so the kit swept every full state |
| BankVaultBugTellerGuard | waitingOrServed | replayed | violated | 6 | 0.06 | violated |  | trace | TellerWithVaultStandIn trace of 6 states replayed as a full run of 6 that breaks the claim |
| BankVaultBugTellerGuard | stopping (built in) | full (kit sweep) | held | 5131 | 1.13 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated waitingOrServed, and it stops at its first finding, so the kit swept every full state |
| BankVaultHoldsFirstAlwaysPaid | NoQueueOverfill | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVaultHoldsFirstAlwaysPaid | NoUnacceptedMessage | full | held | 898 | 0.35 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| BankVaultHoldsFirstAlwaysPaid | everyCustomerLeaves | full | held | 898 | 0.35 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| BankVaultHoldsFirstAlwaysPaid | firstAnswerIsPaid | full | held | 898 | 0.35 | held |  | route | TellerWithVaultStandIn finding: replay found no run of the full system that ends where its claim does (3 states) |
| BankVaultHoldsFirstAlwaysPaid | rightAmount | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVaultHoldsFirstAlwaysPaid | vault.everySlipIsAnswered | full | held | 898 | 0.35 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| BankVaultHoldsFirstAlwaysPaid | vault.notesNeverNegative | full | held | 898 | 0.35 | held |  | route | held on the pieces, but member side: P3 failed |
| BankVaultHoldsFirstAlwaysPaid | waitingOrServed | full | held | 898 | 0.35 | held |  | route | held on the pieces, but holder side: P3 failed |
| BankVaultHoldsFirstAlwaysPaid | stopping (built in) | full | held | 898 | 0.35 | held |  |  | never by pieces (catalog S1) |
| LibraryDesk | NoQueueOverfill | full | held | 284 | 0.14 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness |
| LibraryDesk | NoUnacceptedMessage | full | held | 284 | 0.14 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| LibraryDesk | catalogue.copiesStayInRange | full | held | 284 | 0.14 | held |  | route | held on the pieces, but member side: P3 failed |
| LibraryDesk | everyReaderGetsABook | full | held | 284 | 0.14 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| LibraryDesk | noMixUps | full | held | 284 | 0.14 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness |
| LibraryDesk | stopping (built in) | full | held | 284 | 0.14 | held |  |  | never by pieces (catalog S1) |
| LibraryDeskBugDoubleLend | NoQueueOverfill | full (kit sweep) | held | 1388 | 0.38 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugDoubleLend | NoUnacceptedMessage | full | violated | 318 | 0.11 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| LibraryDeskBugDoubleLend | catalogue.copiesStayInRange | full (kit sweep) | held | 1388 | 0.38 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; member side: the derived promise (NoUnacceptedMessage on the holder's side) is violated; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugDoubleLend | everyReaderGetsABook | undecided | undecided | 318 | 0.11 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| LibraryDeskBugDoubleLend | noMixUps | full (kit sweep) | violated | 1388 | 0.38 | violated (sweep) |  | route | DeskWithCatalogueStandIn finding: replay found no run of the full system that ends where its claim does (2 states); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugDoubleLend | stopping (built in) | full (kit sweep) | violated | 1388 | 0.38 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugForgetHold | NoQueueOverfill | full (kit sweep) | held | 16474 | 4.93 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugForgetHold | NoUnacceptedMessage | full | violated | 100 | 0.07 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| LibraryDeskBugForgetHold | catalogue.copiesStayInRange | full (kit sweep) | held | 16474 | 4.93 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; member side: the derived promise (NoUnacceptedMessage on the holder's side) is violated; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugForgetHold | everyReaderGetsABook | undecided | undecided | 100 | 0.07 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| LibraryDeskBugForgetHold | noMixUps | full (kit sweep) | violated | 16474 | 4.93 | violated (sweep) |  | route | DeskWithCatalogueStandIn finding: replay found no run of the full system that ends where its claim does (2 states); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskBugForgetHold | stopping (built in) | full (kit sweep) | violated | 16474 | 4.93 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| LibraryDeskHoldsOneReaderPerBook | NoQueueOverfill | full | held | 284 | 0.15 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness |
| LibraryDeskHoldsOneReaderPerBook | NoUnacceptedMessage | full | held | 284 | 0.15 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| LibraryDeskHoldsOneReaderPerBook | catalogue.copiesStayInRange | full | held | 284 | 0.15 | held |  | route | held on the pieces, but member side: P3 failed |
| LibraryDeskHoldsOneReaderPerBook | everyReaderGetsABook | full | held | 284 | 0.15 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| LibraryDeskHoldsOneReaderPerBook | noMixUps | full | held | 284 | 0.15 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in CatalogueHarness |
| LibraryDeskHoldsOneReaderPerBook | oneReaderPerBook | full | held | 284 | 0.15 | held |  | route | DeskWithCatalogueStandIn finding: replay found no run of the full system that ends where its claim does (5 states) |
| LibraryDeskHoldsOneReaderPerBook | stopping (built in) | full | held | 284 | 0.15 | held |  |  | never by pieces (catalog S1) |
| ParkingLot | NoQueueOverfill | full | held | 376 | 0.18 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLot | NoUnacceptedMessage | full | held | 376 | 0.18 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ParkingLot | answersOnlyForAskers | full | held | 376 | 0.18 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLot | askingIsNotInside | full | held | 376 | 0.18 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLot | everyArrivalIsAnswered | full | held | 376 | 0.18 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLot | lot.everyCarInTheLaneIsAnswered | full | held | 376 | 0.18 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLot | lot.oneCarABay | full | held | 376 | 0.18 | held |  | route | held on the pieces, but member side: P3 failed |
| ParkingLot | stopping (built in) | full | held | 376 | 0.18 | held |  |  | never by pieces (catalog S1) |
| ParkingLotBugGateForgets | NoQueueOverfill | full (kit sweep) | held | 410 | 0.07 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated askingIsNotInside, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGateForgets | NoUnacceptedMessage | full | held | 410 | 0.13 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ParkingLotBugGateForgets | answersOnlyForAskers | full (kit sweep) | held | 410 | 0.07 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated askingIsNotInside, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGateForgets | askingIsNotInside | replayed | violated | 5 | 0.14 | violated |  | trace | EntryGateWithLotControllerStandIn trace of 5 states replayed as a full run of 5 that breaks the claim |
| ParkingLotBugGateForgets | everyArrivalIsAnswered | full | violated | 410 | 0.13 | violated |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLotBugGateForgets | lot.everyCarInTheLaneIsAnswered | full | held | 410 | 0.13 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLotBugGateForgets | lot.oneCarABay | full | held | 410 | 0.13 | held |  | route | held on the pieces, but member side: P3 failed |
| ParkingLotBugGateForgets | stopping (built in) | full (kit sweep) | violated | 410 | 0.07 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated askingIsNotInside, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGhostDeparture | NoQueueOverfill | full (kit sweep) | held | 481 | 0.09 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGhostDeparture | NoUnacceptedMessage | full | violated | 4 | 0.03 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ParkingLotBugGhostDeparture | answersOnlyForAskers | full (kit sweep) | held | 481 | 0.09 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGhostDeparture | askingIsNotInside | full (kit sweep) | held | 481 | 0.09 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGhostDeparture | everyArrivalIsAnswered | undecided | undecided | 4 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| ParkingLotBugGhostDeparture | lot.everyCarInTheLaneIsAnswered | undecided | undecided | 4 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| ParkingLotBugGhostDeparture | lot.oneCarABay | full (kit sweep) | held | 481 | 0.09 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugGhostDeparture | stopping (built in) | full (kit sweep) | violated | 481 | 0.09 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugWrongCar | NoQueueOverfill | full (kit sweep) | held | 2140 | 0.37 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugWrongCar | NoUnacceptedMessage | full | violated | 195 | 0.06 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ParkingLotBugWrongCar | answersOnlyForAskers | replayed | violated | 9 | 0.09 | violated |  | trace | EntryGateWithLotControllerStandIn trace of 9 states replayed as a full run of 9 that breaks the claim |
| ParkingLotBugWrongCar | askingIsNotInside | full (kit sweep) | held | 2140 | 0.37 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugWrongCar | everyArrivalIsAnswered | undecided | undecided | 195 | 0.06 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| ParkingLotBugWrongCar | lot.everyCarInTheLaneIsAnswered | undecided | undecided | 195 | 0.06 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| ParkingLotBugWrongCar | lot.oneCarABay | full (kit sweep) | held | 2140 | 0.37 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; member side: the derived promise (NoUnacceptedMessage on the holder's side) is violated; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotBugWrongCar | stopping (built in) | full (kit sweep) | violated | 2140 | 0.37 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| ParkingLotHoldsNeverOverfull | NoQueueOverfill | full | held | 376 | 0.22 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLotHoldsNeverOverfull | NoUnacceptedMessage | full | held | 376 | 0.22 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ParkingLotHoldsNeverOverfull | answersOnlyForAskers | full | held | 376 | 0.22 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLotHoldsNeverOverfull | askingIsNotInside | full | held | 376 | 0.22 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in LotControllerHarness |
| ParkingLotHoldsNeverOverfull | everyArrivalIsAnswered | full | held | 376 | 0.22 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLotHoldsNeverOverfull | lot.everyCarInTheLaneIsAnswered | full | held | 376 | 0.22 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ParkingLotHoldsNeverOverfull | lot.oneCarABay | full | held | 376 | 0.22 | held |  | route | held on the pieces, but member side: P3 failed |
| ParkingLotHoldsNeverOverfull | neverMoreCarsThanBays | full | held | 376 | 0.22 | held |  | route | EntryGateWithLotControllerStandIn finding: replay found no run of the full system that ends where its claim does (11 states) |
| ParkingLotHoldsNeverOverfull | stopping (built in) | full | held | 376 | 0.22 | held |  |  | never by pieces (catalog S1) |
| RedTeamChoice | NoQueueOverfill | full (kit sweep) | held | 2 | 0.00 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is violated in PantryHarness; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamChoice | NoUnacceptedMessage | full | violated | 1 | 0.03 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamNested | NoQueueOverfill | full (kit sweep) | held | 28 | 0.01 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamNested | NoUnacceptedMessage | full | violated | 5 | 0.03 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamNested | logger.NoQueueOverfill | full (kit sweep) | held | 28 | 0.01 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamNested | logger.NoUnacceptedMessage | full (kit sweep) | held | 28 | 0.01 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamNested | twoTicks | undecided | undecided | 5 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated NoUnacceptedMessage, and it stops at its first finding) |
| RedTeamNested | stopping (built in) | full (kit sweep) | held | 28 | 0.01 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamOutbox | NoQueueOverfill | full (kit sweep) | held | 14 | 0.00 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated bell.announcedBeforeSecondPress, and it stops at its first finding, so the kit swept every full state |
| RedTeamOutbox | NoUnacceptedMessage | full (kit sweep) | held | 14 | 0.00 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated bell.announcedBeforeSecondPress, and it stops at its first finding, so the kit swept every full state |
| RedTeamOutbox | bell.announcedBeforeSecondPress | full | violated | 6 | 0.02 | violated |  | route | held on the pieces, but member side: P3 failed |
| RedTeamOutbox | stopping (built in) | full (kit sweep) | held | 14 | 0.00 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated bell.announcedBeforeSecondPress, and it stops at its first finding, so the kit swept every full state |
| RedTeamPending | NoQueueOverfill | full | held | 9 | 0.04 | held |  | route | held on the pieces, but holder side: P3 failed |
| RedTeamPending | NoUnacceptedMessage | full | held | 9 | 0.04 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamPending | atMostOneInFlight | full | held | 9 | 0.04 | held |  |  | never by pieces: reads isIdle or pendingDeliveries (catalog S2) |
| RedTeamPending | relay.NoQueueOverfill | full | held | 9 | 0.04 | held |  | route | held on the pieces, but member side: P3 failed |
| RedTeamPending | relay.NoUnacceptedMessage | full | held | 9 | 0.04 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamProcessBranch | NoQueueOverfill | full | held | 3 | 0.02 | held |  | route | held on the pieces, but holder side: P3 failed |
| RedTeamProcessBranch | NoUnacceptedMessage | full | held | 3 | 0.02 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamProcessBranch | neverLit | full | held | 3 | 0.02 | held |  | route | RoomWithLampStandIn finding: replay found no run of the full system that ends where its claim does (3 states) |
| RedTeamProcessBranch | stopping (built in) | full | held | 3 | 0.02 | held |  |  | never by pieces (catalog S1) |
| RedTeamQuiet | NoQueueOverfill | full (kit sweep) | held | 4 | 0.00 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated neverHearsPong, and it stops at its first finding, so the kit swept every full state |
| RedTeamQuiet | NoUnacceptedMessage | full (kit sweep) | held | 4 | 0.00 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated neverHearsPong, and it stops at its first finding, so the kit swept every full state |
| RedTeamQuiet | neverHearsPong | replayed | violated | 4 | 0.03 | violated |  | trace | CallerWithEchoStandIn trace of 4 states replayed as a full run of 4 that breaks the claim |
| RedTeamQuiet | stopping (built in) | full (kit sweep) | violated | 4 | 0.00 | violated (sweep) |  |  | never by pieces (catalog S1); the full check violated neverHearsPong, and it stops at its first finding, so the kit swept every full state |
| RedTeamReachable | NoQueueOverfill | full | held | 3 | 0.03 | held |  | route | held on the pieces, but holder side: P3 failed |
| RedTeamReachable | NoUnacceptedMessage | full | held | 3 | 0.03 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamReachable | coin.flippedTwice | full | notReached | 3 | 0.03 | notReached |  | route | CoinHarness says reached, replay found no run of the full system that ends where its claim does (3 states) |
| RedTeamReachable | headsCanShow | full | notReached | 3 | 0.03 | notReached |  | route | PlayerWithCoinStandIn says reached, replay found no run of the full system that ends where its claim does (2 states) |
| RedTeamRefusal | NoQueueOverfill | full (kit sweep) | held | 2 | 0.00 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated NoUnacceptedMessage, and it stops at its first finding, so the kit swept every full state |
| RedTeamRefusal | NoUnacceptedMessage | full | violated | 1 | 0.03 | violated |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamReserve | NoQueueOverfill | full | held | 8 | 0.04 | held |  | route | held on the pieces, but holder side: P1 failed; holder side: P3 failed |
| RedTeamReserve | NoUnacceptedMessage | full | held | 8 | 0.04 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamReserve | buyer.notBoth | full | held | 8 | 0.04 | held |  | route | ShopWithStockStandIn finding: replay found no run of the full system that ends where its claim does (5 states) |
| RedTeamReserve | stopping (built in) | full | held | 8 | 0.04 | held |  |  | never by pieces (catalog S1) |
| RedTeamStuckChoice | NoQueueOverfill | full | held | 2 | 0.02 | held |  | route | held on the pieces, but holder side: P3 failed |
| RedTeamStuckChoice | NoUnacceptedMessage | full | held | 2 | 0.02 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| RedTeamStuckChoice | twoTicks | full | violated | 2 | 0.02 | violated |  |  | eventually claims go to the full check: rounds per step are not built |
| RedTeamStuckChoice | stopping (built in) | full (kit sweep) | held | 2 | 0.00 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated twoTicks, and it stops at its first finding, so the kit swept every full state |
| SmallDeli | NoQueueOverfill | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeli | NoUnacceptedMessage | full | held | 137843 | 367.48 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| SmallDeli | everyBuzzerComesBack | full | held | 137843 | 367.48 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| SmallDeli | kitchen.NoQueueOverfill | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeli | kitchen.NoUnacceptedMessage | full | held | 137843 | 367.48 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| SmallDeli | kitchen.everySlipIsCalled | full | held | 137843 | 367.48 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| SmallDeli | kitchen.firstInFirstOut | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeli | kitchen.neverOversold | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeli | noBuzzerTwice | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeli | rightSandwich | full | held | 137843 | 367.48 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeli | stopping (built in) | full | held | 137843 | 367.48 | held |  |  | never by pieces (catalog S1) |
| SmallDeliFirstOrder | NoQueueOverfill | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeliFirstOrder | NoUnacceptedMessage | full | held | 137927 | 345.79 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| SmallDeliFirstOrder | everyBuzzerComesBack | full | held | 137927 | 345.79 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| SmallDeliFirstOrder | firstOrderIsTaken | full | held | 137927 | 345.79 | held |  | route | DeliWithKitchenStandIn finding: replay found no run of the full system that ends where its claim does (2 states) |
| SmallDeliFirstOrder | kitchen.NoQueueOverfill | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeliFirstOrder | kitchen.NoUnacceptedMessage | full | held | 137927 | 345.79 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| SmallDeliFirstOrder | kitchen.everySlipIsCalled | full | held | 137927 | 345.79 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| SmallDeliFirstOrder | kitchen.firstInFirstOut | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeliFirstOrder | kitchen.neverOversold | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but member side: P3 failed |
| SmallDeliFirstOrder | noBuzzerTwice | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeliFirstOrder | rightSandwich | full | held | 137927 | 345.79 | held |  | route | held on the pieces, but holder side: P3 failed |
| SmallDeliFirstOrder | stopping (built in) | full | held | 137927 | 345.79 | held |  |  | never by pieces (catalog S1) |
| SmallDeliStaleCounter | NoQueueOverfill | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | NoUnacceptedMessage | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | everyBuzzerComesBack | undecided | undecided | 175 | 0.20 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated rightSandwich, and it stops at its first finding) |
| SmallDeliStaleCounter | kitchen.NoQueueOverfill | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | kitchen.NoUnacceptedMessage | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | kitchen.everySlipIsCalled | undecided | undecided | 175 | 0.20 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated rightSandwich, and it stops at its first finding) |
| SmallDeliStaleCounter | kitchen.firstInFirstOut | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | kitchen.neverOversold | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | noBuzzerTwice | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| SmallDeliStaleCounter | rightSandwich | replayed | violated | 8 | 0.17 | violated |  | trace | DeliWithKitchenStandIn trace of 8 states replayed as a full run of 8 that breaks the claim |
| SmallDeliStaleCounter | stopping (built in) | full (kit sweep) | held | 214505 | 296.99 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated rightSandwich, and it stops at its first finding, so the kit swept every full state |
| Thermostat | NoQueueOverfill | full | held | 50 | 0.05 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| Thermostat | NoUnacceptedMessage | full | held | 50 | 0.05 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| Thermostat | backToOff | full | held | 50 | 0.05 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| Thermostat | fanOnlyWhileRunning | full | held | 50 | 0.05 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| Thermostat | furnace.warmthInRange | full | held | 50 | 0.05 | held |  | route | held on the pieces, but member side: P3 failed |
| Thermostat | runningAtTheAskedLevel | full | held | 50 | 0.05 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| Thermostat | stopping (built in) | full | held | 50 | 0.05 | held |  |  | never by pieces (catalog S1) |
| ThermostatBugCancelStuck | NoQueueOverfill | full (kit sweep) | held | 116 | 0.02 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check stopped, so the kit swept every full state |
| ThermostatBugCancelStuck | NoUnacceptedMessage | full (kit sweep) | held | 116 | 0.02 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check stopped, so the kit swept every full state |
| ThermostatBugCancelStuck | backToOff | undecided | undecided | 15 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (stopped) |
| ThermostatBugCancelStuck | fanOnlyWhileRunning | full (kit sweep) | held | 116 | 0.02 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check stopped, so the kit swept every full state |
| ThermostatBugCancelStuck | furnace.warmthInRange | full (kit sweep) | held | 116 | 0.02 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check stopped, so the kit swept every full state |
| ThermostatBugCancelStuck | runningAtTheAskedLevel | full (kit sweep) | held | 116 | 0.02 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check stopped, so the kit swept every full state |
| ThermostatBugCancelStuck | stopping (built in) | full | violated | 15 | 0.03 | violated |  |  | never by pieces (catalog S1) |
| ThermostatBugEagerVent | NoQueueOverfill | undecided | undecided | 9 | 0.03 | undetermined |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check could not decide it (violated furnace.warmthInRange, and it stops at its first finding) |
| ThermostatBugEagerVent | NoUnacceptedMessage | undecided | undecided | 9 | 0.03 | undetermined |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check could not decide it (violated furnace.warmthInRange, and it stops at its first finding) |
| ThermostatBugEagerVent | backToOff | undecided | undecided | 9 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated furnace.warmthInRange, and it stops at its first finding) |
| ThermostatBugEagerVent | fanOnlyWhileRunning | undecided | undecided | 9 | 0.03 | undetermined |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check could not decide it (violated furnace.warmthInRange, and it stops at its first finding) |
| ThermostatBugEagerVent | furnace.warmthInRange | full | violated | 9 | 0.03 | violated |  | route | held on the pieces, but member side: P3 failed |
| ThermostatBugEagerVent | runningAtTheAskedLevel | undecided | undecided | 9 | 0.03 | undetermined |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check could not decide it (violated furnace.warmthInRange, and it stops at its first finding) |
| ThermostatBugEagerVent | stopping (built in) | undecided | undecided | 9 | 0.03 | - |  |  | never by pieces (catalog S1); the full check ended violated furnace.warmthInRange, and it stops at its first finding |
| ThermostatBugFanStaysOn | NoQueueOverfill | full (kit sweep) | held | 58 | 0.01 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check violated fanOnlyWhileRunning, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugFanStaysOn | NoUnacceptedMessage | full (kit sweep) | held | 58 | 0.01 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated fanOnlyWhileRunning, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugFanStaysOn | backToOff | undecided | undecided | 10 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated fanOnlyWhileRunning, and it stops at its first finding) |
| ThermostatBugFanStaysOn | fanOnlyWhileRunning | replayed | violated | 7 | 0.04 | violated |  | trace | ThermostatWithFurnaceStandIn trace of 6 states replayed as a full run of 7 that breaks the claim |
| ThermostatBugFanStaysOn | furnace.warmthInRange | full (kit sweep) | held | 58 | 0.01 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated fanOnlyWhileRunning, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugFanStaysOn | runningAtTheAskedLevel | full (kit sweep) | held | 58 | 0.01 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check violated fanOnlyWhileRunning, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugFanStaysOn | stopping (built in) | full (kit sweep) | held | 58 | 0.01 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated fanOnlyWhileRunning, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugPilotLight | NoQueueOverfill | full (kit sweep) | held | 78 | 0.01 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check violated runningAtTheAskedLevel, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugPilotLight | NoUnacceptedMessage | full (kit sweep) | held | 78 | 0.01 | held (sweep) |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1); the full check violated runningAtTheAskedLevel, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugPilotLight | backToOff | undecided | undecided | 29 | 0.03 | undetermined |  |  | eventually claims go to the full check: rounds per step are not built; the full check could not decide it (violated runningAtTheAskedLevel, and it stops at its first finding) |
| ThermostatBugPilotLight | fanOnlyWhileRunning | full (kit sweep) | held | 78 | 0.01 | held (sweep) |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness; the full check violated runningAtTheAskedLevel, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugPilotLight | furnace.warmthInRange | full (kit sweep) | held | 78 | 0.01 | held (sweep) |  | route | held on the pieces, but member side: P3 failed; the full check violated runningAtTheAskedLevel, and it stops at its first finding, so the kit swept every full state |
| ThermostatBugPilotLight | runningAtTheAskedLevel | full | violated | 29 | 0.03 | violated |  | route | ThermostatWithFurnaceStandIn finding: replay found no run of the full system that ends where its claim does (2 states) |
| ThermostatBugPilotLight | stopping (built in) | full (kit sweep) | held | 78 | 0.01 | held (sweep) |  |  | never by pieces (catalog S1); the full check violated runningAtTheAskedLevel, and it stops at its first finding, so the kit swept every full state |
| ThermostatHoldsCancelEarly | NoQueueOverfill | full | held | 108 | 0.06 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| ThermostatHoldsCancelEarly | NoUnacceptedMessage | full | held | 108 | 0.06 | held |  |  | never by pieces: a stand-in with more behaviours does not keep refusals (catalog S1) |
| ThermostatHoldsCancelEarly | backToOff | full | held | 108 | 0.06 | held |  |  | eventually claims go to the full check: rounds per step are not built |
| ThermostatHoldsCancelEarly | fanOnlyWhileRunning | full | held | 108 | 0.06 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| ThermostatHoldsCancelEarly | furnace.warmthInRange | full | held | 108 | 0.06 | held |  | route | held on the pieces, but member side: P3 failed |
| ThermostatHoldsCancelEarly | runningAtTheAskedLevel | full | held | 108 | 0.06 | held |  | route | held on the pieces, but holder side: P3 failed; holder side: the stand-in's door promise is undetermined in FurnaceHarness |
| ThermostatHoldsCancelEarly | stopping (built in) | full | held | 108 | 0.06 | held |  |  | never by pieces (catalog S1) |

## Each system's checks, premises and sweeps

**BankVault** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| TellerWithVaultStandIn | 288 | 0.16 |
| VaultHarness | 130 | 0.05 |
| Teller | 898 | 0.35 |

- P1 stand-in covers the member: held, 552 edges, 0 uncovered, 347 states, 0.07 s
- P3 environment covers the holder: FAILED, 756 edges, 144 uncovered, 418 states, 0.15 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 144 holder drains have no environment step; uncovered, e.g. deliver_vault_outputs takes the output paid(customer: ann, amount: ten); deliver_vault_outputs takes the output refused(customer: ann); deliver_vault_outputs takes the output paid(customer: ann, amount: twenty)
- holder side void: P3 failed
- member side void: P3 failed

**BankVaultBugShortPay** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| TellerWithVaultStandIn | 79 | 0.04 |
| VaultHarness | 130 | 0.04 |
| Teller | 713 | 0.18 |

- P1 stand-in covers the member: held, 552 edges, 0 uncovered, 347 states, 0.06 s
- P3 environment covers the holder: FAILED, 932 edges, 182 uncovered, 481 states, 0.17 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 182 holder drains have no environment step; uncovered, e.g. deliver_vault_outputs takes the output paid(customer: ann, amount: ten); deliver_vault_outputs takes the output refused(customer: ann); deliver_vault_outputs takes the output paid(customer: ann, amount: twenty)
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated rightAmount, and it stops at its first finding
- kit sweep of TellerWithVaultStandIn: 351 states, 0.07 s; invariants violated: rightAmount
- kit sweep of Teller: 903 states, 0.18 s; invariants violated: rightAmount

**BankVaultBugTellerGuard** (test run 15 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| TellerWithVaultStandIn | 116 | 0.06 |
| VaultHarness | 130 | 0.04 |
| Teller | 85 | 0.05 |

- P1 stand-in covers the member: held, 552 edges, 0 uncovered, 347 states, 0.08 s
- P3 environment covers the holder: FAILED, 53424 edges, 6912 uncovered, 12226 states, 8.06 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 6912 holder drains have no environment step; uncovered, e.g. deliver_vault_outputs takes the output paid(customer: ann, amount: ten); deliver_vault_outputs takes the output refused(customer: ann); deliver_vault_outputs takes the output paid(customer: ann, amount: twenty)
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated waitingOrServed, and it stops at its first finding
- kit sweep of TellerWithVaultStandIn: 12096 states, 2.91 s; invariants violated: waitingOrServed
- kit sweep of Teller: 5131 states, 1.13 s; invariants violated: waitingOrServed

**BankVaultHoldsFirstAlwaysPaid** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| TellerWithVaultStandIn | 53 | 0.04 |
| VaultHarness | 130 | 0.04 |
| Teller | 898 | 0.35 |

- P1 stand-in covers the member: held, 552 edges, 0 uncovered, 347 states, 0.06 s
- P3 environment covers the holder: FAILED, 2304 edges, 480 uncovered, 1028 states, 0.41 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 480 holder drains have no environment step; uncovered, e.g. deliver_vault_outputs takes the output paid(customer: ann, amount: ten); deliver_vault_outputs takes the output refused(customer: ann); deliver_vault_outputs takes the output paid(customer: ann, amount: twenty)
- holder side void: P3 failed
- member side void: P3 failed
- kit sweep of TellerWithVaultStandIn: 898 states, 0.19 s; invariants violated: firstAnswerIsPaid

**LibraryDesk** (test run 6 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeskWithCatalogueStandIn | 444 | 0.19 |
| CatalogueHarness | 65 | 0.03 |
| Desk | 284 | 0.14 |

- P1 stand-in covers the member: held, 4816 edges, 0 uncovered, 3681 states, 1.41 s
- P3 environment covers the holder: FAILED, 1036 edges, 288 uncovered, 2488 states, 0.94 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 288 holder drains have no environment step; uncovered, e.g. deliver_catalogue_outputs takes the output lend(reader: ann, book: atlas); deliver_catalogue_outputs takes the output onHold(reader: ann, book: atlas); deliver_catalogue_outputs takes the output lend(reader: ann, book: novel)
- holder side void: P3 failed; the stand-in's door promise is undetermined in CatalogueHarness
- member side void: P3 failed
- kit sweep of CatalogueHarness: 2044 states, 0.23 s; invariants violated: none; a state stops

**LibraryDeskBugDoubleLend** (test run 12 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeskWithCatalogueStandIn | 324 | 0.10 |
| CatalogueHarness | 65 | 0.03 |
| Desk | 318 | 0.11 |

- P1 stand-in covers the member: held, 10668 edges, 0 uncovered, 8677 states, 2.79 s
- P3 environment covers the holder: FAILED, 12284 edges, 3640 uncovered, 8712 states, 3.99 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 3640 holder drains have no environment step; uncovered, e.g. deliver_catalogue_outputs takes the output lend(reader: ann, book: atlas); deliver_catalogue_outputs takes the output onHold(reader: ann, book: atlas); deliver_catalogue_outputs takes the output lend(reader: ann, book: novel)
- holder side void: P3 failed; the stand-in's door promise is undetermined in CatalogueHarness
- member side void: P3 failed; the derived promise (NoUnacceptedMessage on the holder's side) is violated
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of DeskWithCatalogueStandIn: 4824 states, 1.23 s; invariants violated: NoUnacceptedMessage, noMixUps
- kit sweep of CatalogueHarness: 3888 states, 0.44 s; invariants violated: none; a state stops
- kit sweep of Desk: 1388 states, 0.38 s; invariants violated: NoUnacceptedMessage, noMixUps; a state stops

**LibraryDeskBugForgetHold** (test run 28 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeskWithCatalogueStandIn | 64 | 0.04 |
| CatalogueHarness | 65 | 0.03 |
| Desk | 100 | 0.07 |

- P1 stand-in covers the member: held, 4816 edges, 0 uncovered, 3681 states, 1.44 s
- P3 environment covers the holder: FAILED, 50376 edges, 18796 uncovered, 23040 states, 12.39 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 18796 holder drains have no environment step; uncovered, e.g. deliver_catalogue_outputs takes the output lend(reader: ann, book: atlas); deliver_catalogue_outputs takes the output onHold(reader: ann, book: atlas); deliver_catalogue_outputs takes the output lend(reader: ann, book: novel)
- holder side void: P3 failed; the stand-in's door promise is undetermined in CatalogueHarness
- member side void: P3 failed; the derived promise (NoUnacceptedMessage on the holder's side) is violated
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of DeskWithCatalogueStandIn: 20996 states, 5.87 s; invariants violated: NoUnacceptedMessage, noMixUps
- kit sweep of CatalogueHarness: 2044 states, 0.23 s; invariants violated: none; a state stops
- kit sweep of Desk: 16474 states, 4.93 s; invariants violated: NoUnacceptedMessage, noMixUps; a state stops

**LibraryDeskHoldsOneReaderPerBook** (test run 6 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeskWithCatalogueStandIn | 176 | 0.07 |
| CatalogueHarness | 65 | 0.03 |
| Desk | 284 | 0.15 |

- P1 stand-in covers the member: held, 4816 edges, 0 uncovered, 3681 states, 1.56 s
- P3 environment covers the holder: FAILED, 1036 edges, 288 uncovered, 2488 states, 0.99 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 288 holder drains have no environment step; uncovered, e.g. deliver_catalogue_outputs takes the output lend(reader: ann, book: atlas); deliver_catalogue_outputs takes the output onHold(reader: ann, book: atlas); deliver_catalogue_outputs takes the output lend(reader: ann, book: novel)
- holder side void: P3 failed; the stand-in's door promise is undetermined in CatalogueHarness
- member side void: P3 failed
- kit sweep of DeskWithCatalogueStandIn: 444 states, 0.10 s; invariants violated: oneReaderPerBook
- kit sweep of CatalogueHarness: 2044 states, 0.24 s; invariants violated: none; a state stops

**ParkingLot** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| EntryGateWithLotControllerStandIn | 230 | 0.12 |
| LotControllerHarness | 16 | 0.02 |
| EntryGate | 376 | 0.18 |

- P1 stand-in covers the member: held, 1344 edges, 0 uncovered, 974 states, 0.20 s
- P3 environment covers the holder: FAILED, 528 edges, 132 uncovered, 604 states, 0.17 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 132 holder drains have no environment step; uncovered, e.g. deliver_lot_outputs takes the output enter(car: blue); deliver_lot_outputs takes the output full(car: blue); deliver_lot_outputs takes the output enter(car: green)
- holder side void: P3 failed; the stand-in's door promise is undetermined in LotControllerHarness
- member side void: P3 failed
- kit sweep of LotControllerHarness: 374 states, 0.03 s; invariants violated: none; a state stops

**ParkingLotBugGateForgets** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| EntryGateWithLotControllerStandIn | 378 | 0.13 |
| LotControllerHarness | 16 | 0.02 |
| EntryGate | 410 | 0.13 |

- P1 stand-in covers the member: held, 1344 edges, 0 uncovered, 974 states, 0.20 s
- P3 environment covers the holder: FAILED, 792 edges, 198 uncovered, 752 states, 0.20 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 198 holder drains have no environment step; uncovered, e.g. deliver_lot_outputs takes the output enter(car: blue); deliver_lot_outputs takes the output full(car: blue); deliver_lot_outputs takes the output enter(car: green)
- holder side void: P3 failed; the stand-in's door promise is undetermined in LotControllerHarness
- member side void: P3 failed
- full check: violated askingIsNotInside, and it stops at its first finding
- kit sweep of EntryGateWithLotControllerStandIn: 378 states, 0.07 s; invariants violated: askingIsNotInside; a state stops
- kit sweep of LotControllerHarness: 374 states, 0.03 s; invariants violated: none; a state stops
- kit sweep of EntryGate: 410 states, 0.07 s; invariants violated: askingIsNotInside; a state stops

**ParkingLotBugGhostDeparture** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| EntryGateWithLotControllerStandIn | 230 | 0.13 |
| LotControllerHarness | 16 | 0.02 |
| EntryGate | 4 | 0.03 |

- P1 stand-in covers the member: held, 1344 edges, 0 uncovered, 974 states, 0.18 s
- P3 environment covers the holder: FAILED, 594 edges, 132 uncovered, 604 states, 0.17 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 132 holder drains have no environment step; uncovered, e.g. deliver_lot_outputs takes the output enter(car: blue); deliver_lot_outputs takes the output full(car: blue); deliver_lot_outputs takes the output enter(car: green)
- holder side void: P3 failed; the stand-in's door promise is undetermined in LotControllerHarness
- member side void: P3 failed
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of LotControllerHarness: 374 states, 0.03 s; invariants violated: none; a state stops
- kit sweep of EntryGate: 481 states, 0.09 s; invariants violated: NoUnacceptedMessage; a state stops

**ParkingLotBugWrongCar** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| EntryGateWithLotControllerStandIn | 136 | 0.05 |
| LotControllerHarness | 16 | 0.02 |
| EntryGate | 195 | 0.06 |

- P1 stand-in covers the member: held, 1344 edges, 0 uncovered, 974 states, 0.19 s
- P3 environment covers the holder: FAILED, 2145 edges, 618 uncovered, 1375 states, 0.38 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 618 holder drains have no environment step; uncovered, e.g. deliver_lot_outputs takes the output enter(car: blue); deliver_lot_outputs takes the output full(car: blue); deliver_lot_outputs takes the output enter(car: green)
- holder side void: P3 failed; the stand-in's door promise is undetermined in LotControllerHarness
- member side void: P3 failed; the derived promise (NoUnacceptedMessage on the holder's side) is violated
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of EntryGateWithLotControllerStandIn: 1001 states, 0.19 s; invariants violated: NoUnacceptedMessage, answersOnlyForAskers
- kit sweep of LotControllerHarness: 374 states, 0.03 s; invariants violated: none; a state stops
- kit sweep of EntryGate: 2140 states, 0.37 s; invariants violated: NoUnacceptedMessage, answersOnlyForAskers; a state stops

**ParkingLotHoldsNeverOverfull** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| EntryGateWithLotControllerStandIn | 230 | 0.13 |
| LotControllerHarness | 16 | 0.02 |
| EntryGate | 376 | 0.22 |

- P1 stand-in covers the member: held, 1344 edges, 0 uncovered, 974 states, 0.21 s
- P3 environment covers the holder: FAILED, 528 edges, 132 uncovered, 604 states, 0.16 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 132 holder drains have no environment step; uncovered, e.g. deliver_lot_outputs takes the output enter(car: blue); deliver_lot_outputs takes the output full(car: blue); deliver_lot_outputs takes the output enter(car: green)
- holder side void: P3 failed; the stand-in's door promise is undetermined in LotControllerHarness
- member side void: P3 failed
- kit sweep of EntryGateWithLotControllerStandIn: 230 states, 0.05 s; invariants violated: neverMoreCarsThanBays
- kit sweep of LotControllerHarness: 374 states, 0.03 s; invariants violated: none; a state stops

**RedTeamChoice** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| CookWithPantryStandIn | 5 | 0.03 |
| PantryHarness | 2 | 0.03 |
| Cook | 1 | 0.03 |

- P1 stand-in covers the member: held, 1 edges, 0 uncovered, 2 states, 0.01 s
- P3 environment covers the holder: FAILED, 5 edges, 2 uncovered, 7 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 2 holder drains have no environment step; uncovered, e.g. deliver_pantry_outputs takes the output fresh; deliver_pantry_outputs takes the output stale
- holder side void: P3 failed; the stand-in's door promise is violated in PantryHarness
- member side void: P3 failed
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of PantryHarness: 2 states, 0.00 s; invariants violated: none
- kit sweep of Cook: 2 states, 0.00 s; invariants violated: NoUnacceptedMessage

**RedTeamNested** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| AppWithLoggerStandIn | 8 | 0.02 |
| LoggerHarness | 16 | 0.03 |
| App | 5 | 0.03 |

- P1 stand-in covers the member: held, 44 edges, 0 uncovered, 20 states, 0.02 s
- P3 environment covers the holder: FAILED, 8 edges, 3 uncovered, 24 states, 0.01 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 3 holder drains have no environment step; uncovered, e.g. deliver_logger_outputs takes the output tick; deliver_logger_outputs takes the output tick; deliver_logger_outputs takes the output tick
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of App: 28 states, 0.01 s; invariants violated: NoUnacceptedMessage

**RedTeamOutbox** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| RingerWithBellStandIn | 35 | 0.02 |
| BellHarness | 8 | 0.02 |
| Ringer | 6 | 0.02 |

- P1 stand-in covers the member: held, 7 edges, 0 uncovered, 8 states, 0.01 s
- P3 environment covers the holder: FAILED, 54 edges, 17 uncovered, 43 states, 0.01 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 17 holder drains have no environment step; uncovered, e.g. deliver_bell_outputs takes the output ready; deliver_bell_outputs takes the output rang; deliver_bell_outputs takes the output ready
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated bell.announcedBeforeSecondPress, and it stops at its first finding
- kit sweep of Ringer: 14 states, 0.00 s; invariants violated: bell.announcedBeforeSecondPress

**RedTeamPending** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| SourceWithRelayStandIn | 5 | 0.03 |
| RelayHarness | 12 | 0.03 |
| Source | 9 | 0.04 |

- P1 stand-in covers the member: held, 18 edges, 0 uncovered, 12 states, 0.01 s
- P3 environment covers the holder: FAILED, 4 edges, 0 uncovered, 17 states, 0.01 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 0 holder drains have no environment step
- holder side void: P3 failed
- member side void: P3 failed

**RedTeamProcessBranch** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| RoomWithLampStandIn | 5 | 0.02 |
| LampHarness | 3 | 0.02 |
| Room | 3 | 0.02 |

- P1 stand-in covers the member: held, 4 edges, 0 uncovered, 4 states, 0.01 s
- P3 environment covers the holder: FAILED, 30 edges, 8 uncovered, 19 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 8 holder drains have no environment step; uncovered, e.g. deliver_lamp_outputs takes the output lit; deliver_lamp_outputs takes the output lit; deliver_lamp_outputs takes the output lit
- holder side void: P3 failed
- member side void: P3 failed
- kit sweep of RoomWithLampStandIn: 16 states, 0.00 s; invariants violated: neverLit

**RedTeamQuiet** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| CallerWithEchoStandIn | 3 | 0.02 |
| EchoHarness | 4 | 0.02 |
| Caller | 3 | 0.02 |

- P1 stand-in covers the member: held, 6 edges, 0 uncovered, 6 states, 0.01 s
- P3 environment covers the holder: FAILED, 7 edges, 1 uncovered, 8 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 1 holder drains have no environment step; uncovered, e.g. deliver_echo_outputs takes the output pong
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated neverHearsPong, and it stops at its first finding
- kit sweep of CallerWithEchoStandIn: 4 states, 0.00 s; invariants violated: neverHearsPong
- kit sweep of Caller: 4 states, 0.00 s; invariants violated: neverHearsPong; a state stops

**RedTeamReachable** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| PlayerWithCoinStandIn | 5 | 0.03 |
| CoinHarness | 8 | 0.02 |
| Player | 3 | 0.03 |

- P1 stand-in covers the member: held, 8 edges, 0 uncovered, 8 states, 0.01 s
- P3 environment covers the holder: FAILED, 4 edges, 1 uncovered, 13 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 1 holder drains have no environment step; uncovered, e.g. deliver_coin_outputs takes the output heads
- holder side void: P3 failed
- member side void: P3 failed

**RedTeamRefusal** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| WalkerWithTurnstileStandIn | 3 | 0.03 |
| TurnstileHarness | 3 | 0.02 |
| Walker | 1 | 0.03 |

- P1 stand-in covers the member: held, 2 edges, 0 uncovered, 3 states, 0.01 s
- P3 environment covers the holder: FAILED, 2 edges, 0 uncovered, 6 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 0 holder drains have no environment step
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated NoUnacceptedMessage, and it stops at its first finding
- kit sweep of Walker: 2 states, 0.00 s; invariants violated: NoUnacceptedMessage

**RedTeamReserve** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ShopWithStockStandIn | 16 | 0.04 |
| Shop | 8 | 0.04 |

- P1 stand-in covers the member: FAILED, 0 edges, 0 uncovered, 0 states, 0.00 s; no harness: the member's graph cannot be walked
- P3 environment covers the holder: FAILED, 0 edges, 0 uncovered, 0 states, 0.00 s; no harness
- holder side void: P1 failed; P3 failed
- member side void: P1 failed; P3 failed; no harness
- kit sweep of ShopWithStockStandIn: 20 states, 0.00 s; invariants violated: buyer.notBoth

**RedTeamStuckChoice** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| AppWithLoggerStandIn | 12 | 0.02 |
| LoggerHarness | 4 | 0.02 |
| App | 2 | 0.02 |

- P1 stand-in covers the member: held, 4 edges, 0 uncovered, 4 states, 0.01 s
- P3 environment covers the holder: FAILED, 24 edges, 6 uncovered, 16 states, 0.00 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 6 holder drains have no environment step; uncovered, e.g. deliver_logger_outputs takes the output tick; deliver_logger_outputs takes the output tick; deliver_logger_outputs takes the output tick
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated twoTicks, and it stops at its first finding
- kit sweep of App: 2 states, 0.00 s; invariants violated: none

**SmallDeli** (test run 440 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeliWithKitchenStandIn | 5318 | 3.28 |
| KitchenHarness | 10684 | 13.20 |
| Deli | 137843 | 367.48 |

- P1 stand-in covers the member: held, 108852 edges, 0 uncovered, 39451 states, 30.29 s
- P3 environment covers the holder: FAILED, 14124 edges, 4452 uncovered, 16002 states, 20.86 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 4452 holder drains have no environment step; uncovered, e.g. deliver_kitchen_outputs takes the output taken(number: one); deliver_kitchen_outputs takes the output eightySixed(number: one, item: blt); deliver_kitchen_outputs takes the output taken(number: one)
- holder side void: P3 failed
- member side void: P3 failed
- kit sweep of DeliWithKitchenStandIn: 5318 states, 1.34 s; invariants violated: none

**SmallDeliFirstOrder** (test run 420 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeliWithKitchenStandIn | 10783 | 4.33 |
| KitchenHarness | 10684 | 12.69 |
| Deli | 137927 | 345.79 |

- P1 stand-in covers the member: held, 108852 edges, 0 uncovered, 39451 states, 28.97 s
- P3 environment covers the holder: FAILED, 28646 edges, 9044 uncovered, 21467 states, 22.37 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 9044 holder drains have no environment step; uncovered, e.g. deliver_kitchen_outputs takes the output taken(number: one); deliver_kitchen_outputs takes the output eightySixed(number: one, item: blt); deliver_kitchen_outputs takes the output taken(number: one)
- holder side void: P3 failed
- member side void: P3 failed
- kit sweep of DeliWithKitchenStandIn: 10783 states, 2.61 s; invariants violated: firstOrderIsTaken

**SmallDeliStaleCounter** (test run 365 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| DeliWithKitchenStandIn | 346 | 0.13 |
| KitchenHarness | 10684 | 13.01 |
| Deli | 175 | 0.20 |

- P1 stand-in covers the member: held, 108852 edges, 0 uncovered, 39451 states, 27.71 s
- P3 environment covers the holder: FAILED, 22782 edges, 6264 uncovered, 18702 states, 20.76 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 6264 holder drains have no environment step; uncovered, e.g. deliver_kitchen_outputs takes the output taken(number: one); deliver_kitchen_outputs takes the output eightySixed(number: one, item: blt); deliver_kitchen_outputs takes the output taken(number: one)
- holder side void: P3 failed
- member side void: P3 failed
- full check: violated rightSandwich, and it stops at its first finding
- kit sweep of DeliWithKitchenStandIn: 8018 states, 1.98 s; invariants violated: rightSandwich
- kit sweep of Deli: 214505 states, 296.99 s; invariants violated: rightSandwich

**Thermostat** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 124 | 0.09 |
| FurnaceHarness | 15 | 0.03 |
| Thermostat | 50 | 0.05 |

- P1 stand-in covers the member: held, 102 edges, 0 uncovered, 87 states, 0.05 s
- P3 environment covers the holder: FAILED, 492 edges, 88 uncovered, 204 states, 0.07 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 88 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- kit sweep of ThermostatWithFurnaceStandIn: 124 states, 0.03 s; invariants violated: none
- kit sweep of FurnaceHarness: 80 states, 0.01 s; invariants violated: none; a state stops

**ThermostatBugCancelStuck** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 252 | 0.15 |
| FurnaceHarness | 15 | 0.03 |
| Thermostat | 15 | 0.03 |

- P1 stand-in covers the member: held, 102 edges, 0 uncovered, 87 states, 0.05 s
- P3 environment covers the holder: FAILED, 1044 edges, 192 uncovered, 332 states, 0.11 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 192 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- full check: stopped
- kit sweep of ThermostatWithFurnaceStandIn: 252 states, 0.06 s; invariants violated: none
- kit sweep of FurnaceHarness: 80 states, 0.01 s; invariants violated: none; a state stops
- kit sweep of Thermostat: 116 states, 0.02 s; invariants violated: none; a state stops

**ThermostatBugEagerVent** (test run 174 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 252 | 0.15 |
| FurnaceHarness | 15 | 0.02 |
| Thermostat | 9 | 0.03 |

- P1 stand-in covers the member: held, 98 edges, 0 uncovered, 83 states, 0.04 s
- P3 environment covers the holder: FAILED, 1060 edges, 192 uncovered, 328 states, 0.12 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 192 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- full check: violated furnace.warmthInRange, and it stops at its first finding
- kit sweep of ThermostatWithFurnaceStandIn: 252 states, 0.06 s; invariants violated: none
- kit sweep of FurnaceHarness: 76 states, 0.01 s; invariants violated: none; a state stops
- kit sweep of Thermostat: 1000004 states, 168.35 s, stopped at its limit; invariants violated: furnace.warmthInRange

**ThermostatBugFanStaysOn** (test run 4 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 21 | 0.03 |
| FurnaceHarness | 15 | 0.02 |
| Thermostat | 10 | 0.03 |

- P1 stand-in covers the member: held, 102 edges, 0 uncovered, 87 states, 0.05 s
- P3 environment covers the holder: FAILED, 566 edges, 102 uncovered, 223 states, 0.07 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 102 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- full check: violated fanOnlyWhileRunning, and it stops at its first finding
- kit sweep of ThermostatWithFurnaceStandIn: 143 states, 0.03 s; invariants violated: fanOnlyWhileRunning
- kit sweep of FurnaceHarness: 80 states, 0.01 s; invariants violated: none; a state stops
- kit sweep of Thermostat: 58 states, 0.01 s; invariants violated: fanOnlyWhileRunning

**ThermostatBugPilotLight** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 25 | 0.05 |
| FurnaceHarness | 15 | 0.02 |
| Thermostat | 29 | 0.03 |

- P1 stand-in covers the member: held, 102 edges, 0 uncovered, 87 states, 0.05 s
- P3 environment covers the holder: FAILED, 828 edges, 144 uncovered, 291 states, 0.10 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 144 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- full check: violated runningAtTheAskedLevel, and it stops at its first finding
- kit sweep of ThermostatWithFurnaceStandIn: 204 states, 0.04 s; invariants violated: runningAtTheAskedLevel
- kit sweep of FurnaceHarness: 87 states, 0.01 s; invariants violated: none; a state stops
- kit sweep of Thermostat: 78 states, 0.01 s; invariants violated: runningAtTheAskedLevel

**ThermostatHoldsCancelEarly** (test run 3 s)

| Check | States | Seconds |
| --- | ---: | ---: |
| ThermostatWithFurnaceStandIn | 252 | 0.17 |
| FurnaceHarness | 15 | 0.02 |
| Thermostat | 108 | 0.06 |

- P1 stand-in covers the member: held, 102 edges, 0 uncovered, 87 states, 0.05 s
- P3 environment covers the holder: FAILED, 1060 edges, 192 uncovered, 332 states, 0.12 s; the harness holds the member @Owned (R5): its outputs never wait and its process runs inside the harness's turns, so P3 fails whatever the edges say; 192 holder drains have no environment step; uncovered, e.g. deliver_furnace_outputs takes the output reached(level: low, cycle: false); deliver_furnace_outputs takes the output cold(cycle: false); deliver_furnace_outputs takes the output reached(level: low, cycle: false)
- holder side void: P3 failed; the stand-in's door promise is undetermined in FurnaceHarness
- member side void: P3 failed
- kit sweep of ThermostatWithFurnaceStandIn: 252 states, 0.06 s; invariants violated: none
- kit sweep of FurnaceHarness: 80 states, 0.01 s; invariants violated: none; a state stops

## Library gaps met (not changed: top-level Sources/ is not edited here)

- `#check` stops at its first finding and leaves every other claim *undetermined* (`Sources/Testing/CheckReport.swift`,
  `Outcome.violated`: "The first by name when several fail"). The kit sweeps invariants itself; eventually claims of a
  buggy variant stay undecided. Wanted: a way to go on past a finding, or `claims:` by name at run time.
- An `@Owned` member's input called from the holder's action is not a move in `RecordedTurn`
  (`Sources/SwiftTLA/Checker/SystemMachine+Trace.swift`, `_recordedTurn`: the harness's `deliver` shows only its
  own move and the handler's output, not `kitchen.accept(...)`). P1 learns the input from the door instead.
- A model alone prints its outputs qualified (`describeEffects`: `taken(number: SplitShared.Buzzer.one)`); a recorded
  turn prints them plain (`taken(number: one)`). The kit strips qualifiers before comparing.
- The gate refuses `isIdle` in a claim ("`isIdle` is not a property, parameter or `let` of this model",
  RedTeamQuiet/Quiet.swift), though the docs allow it; the kit still sends any claim reading `isIdle` or
  `pendingDeliveries` to the full check (`claimsReadingIdleOrPending`).
- Rounds for eventually claims need four things the library does not offer an outside caller (DESIGN.md, "What
  rounds need from the library"); liveness stays with the full check.
