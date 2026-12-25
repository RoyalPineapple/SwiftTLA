# Services at PR 704's head (9029c16dc)

- Head: **9029c16dc366ad2eec774595e40ea20d8e8cc709** (`claude/project-thread-hvng2x`), read with `gh api …/pulls/704`.
- Build: `/home/user/rev/pr646` detached at that head. I built `SwiftTLAMacros`, `SwiftTLATesting`, `SwiftTLADeclarations` and `swifttla-export` with `-j 3`. They were already current.
- Setup, as in `cases/cc704.sh`:
  - One target `probe` holding the fixtures ServiceCallFixtures and ServiceThrowsFixtures, my 197b9838 models (ZZPinger, ZZKeep, ZZLoopAsk) and my 677 models (ZZPanel, ZZPing, ZZOne, ZZPanelHolder, ZZTrapArg, ZZTrapArgReply, ZZMemArg, ZZHolderArg, ZZMemB, ZZTwo).
  - A gate record from `swifttla-export --record SwiftTLAGateRecord.swift --module probe`. The gate accepted all 24 models.
  - Compiled with `-package-name pr646` and `@_spi(Checking) @testable import SwiftTLA`. `checkReport` is now `@_spi(Checking)`.
- Files are in `review-704/services/`: the sources, the record and `tlc/`.

## Verdict: PASS

Results are the same as my passes on 197b9838 and e3836c87. This is the first time holders whose members ask ran end to end with a gate record. One new note follows.

## Check vs TLC (RAN)

| Model | Swift states / edges | TLC distinct / edges |
|---|---|---|
| ServicePayment | 11 / 14 | 11 / 14 |
| ServiceLock | 4 / 4 | 4 / 4 |
| FailingPayment | 12 / 16 | 12 / 16 |
| FailingRefund | 43 / 78 | 43 / 78 |
| LibraryVisit | 7 / 10 | 7 / 10 |
| NarrowedReply | 5 / 6 | 5 / 6 |
| ZZPinger | 3 / 3 | 3 / 3 |
| ZZKeep | 25 / 33 | 25 / 33 (stopped at a deadlock, as before) |
| ZZPanel / ZZPing / ZZOne | 7/12, 2/3, 6/6 (the hand counts) | the same |
| ZZPanelHolder | 7 / 12 | 7 / 12 |
| **ZZTwo** (two members with the same service, plus one with a clashing name) | **98 / 434** | **98 / 434** |
| LibraryBranch (holder whose member asks) | 7 / 10 | 7 / 10 |
| AdmittingHolder | 3 / 2 | n/a |

Trapping arguments:
- ZZTrapArg, ZZTrapArgReply, ZZHolderArg (holder state in a member's argument) and TrappingRequestArgument: Swift crashes with division by zero, and TLC reports `go_defined` (`visit_defined`) violated.
- The ZZTrapArg app traps.

## Apps with seeded gateways (RAN)

| Run | Result |
|---|---|
| ServicePayment, 100 seeds × 3 | 1 charge per pay, state matches the reply. bad=0 |
| Concurrent: 8 parallel `send(.pay)`, 50 seeds | charges = accepted sends. bad=0 |
| FailingPayment, 100 seeds | 1 call, outcome matches. bad=0 |
| ServiceLock, 5 unlocks | 5 waits, ends locked |
| ZZKeep, 50 seeds | 2 calls, yes=2. bad=0 |
| ZZLoopAsk | keeps asking; replies decide yes/no |
| LibraryVisit, 100 seeds | exact call pattern, 3rd visit refused. bad=0 |
| ZZPanel, 300 seeds × 3 | every step on the check graph (12/12 edges seen), 2 or 3 calls per step, 0 calls on refusal. bad=0 |
| ZZPanelHolder, 100 seeds | exact calls, 0 on refusal. bad=0 |
| ZZTwo, 200 seeds × 6 random sends | one call per step, each to the right member with the right argument, state = reply, 0 on refusal. bad=0 |
| LibraryBranch actor | calls `note, open false, note, open true, shelf bottom`; 3rd go refused; found=true |

## No gateway (`machine.send`, RAN)

| Model | Result |
|---|---|
| LibraryVisit, ZZPanel (single models answered in place) | throw `ServiceWithoutGateway` |
| ServicePayment (awaits a service) | returns with `paying=true` and waits; nothing invented, no throw (N2 from 197b9838, unchanged) |
| **LibraryBranch (holder whose member asks)** | **traps**: `ServiceCalls.swift:282` "A request answered in place runs on the app's gateway, and this model has none here." |

## Differences from earlier passes

- **New note (LOW).** A holder whose members ask, sent without a gateway through `machine.send`, stops the program instead of throwing `ServiceWithoutGateway`. A single model throws. In both cases no reply is made up. The holder can't be reached without a gateway through `MachineActor`, which requires `services:`.
- Unchanged from earlier:
  - 197b9838 N1: the `_runHeld` reply accounting cannot be reached (`_HeldRunning` is false for models that await services).
  - 197b9838 N3: a process that loops only on a Void request pings once, then stops.

## Not covered

- The PR's own test suites.
- `@Linked` members that ask.
- Liveness with requests.
