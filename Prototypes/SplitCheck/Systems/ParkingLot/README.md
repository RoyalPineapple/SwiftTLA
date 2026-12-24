# ParkingLot

> Historical: the measurements and harness behaviour below are from the first hand-written pieces (old rules: a door
> harness holding the member `@Owned`). `Split/` now holds split-gen's output (DESIGN.md, "Pieces of one wall"); the
> current verdicts, premises and sizes are in `../../RESULTS.md`.

An entry gate (`EntryGate`, the holder) and the lot controller behind it (`LotController`, the member), one wall:
`@Linked(capacity: 1) var lot = LotController()`. Three cars, two bays. Cars queue in the lot's `lane`; its process
gives the car at the front the first free bay and says `enter(car:)`, or says `full(car:)`. The gate never learns
which bay a car is in, or how many are taken.

The stand-in keeps `lane` (each answer's car is `lane[0]`) and drops `parked`: the two bay tests become free choices,
`depart(car:)` keeps an empty body, and its guard `try #when(parked.contains { ... })` (`Lot.swift:32`) is removed.
So the gate's liveness claim is not decided on the split (DESIGN.md, Liveness), and the refusal of `depart` is lost
(see `ParkingLotBugGhostDeparture`).

## Claims

| Claim | Model | Says |
| --- | --- | --- |
| `answersOnlyForAskers` | EntryGate | the gate never hears `enter` or `full` for a car it is not asking about |
| `askingIsNotInside` | EntryGate | no car is both asking and inside |
| `everyArrivalIsAnswered` | EntryGate | always eventually, each car is not asking |
| `lot.oneCarABay` | LotController | no bay holds two cars |
| `lot.everyCarInTheLaneIsAnswered` | LotController | always eventually, each car is out of the lane |
| `NoUnacceptedMessage` | built in | the gate never sends `arrive` for a car in the lane (`Lot.swift:27`, kept) or `depart` for a car not parked (`Lot.swift:32`, lost by the stand-in) |

## Variants

| Folder | Kind | What changed |
| --- | --- | --- |
| `ParkingLotBugGateForgets` | bug in H | on `enter` the gate lets the car in but keeps it on its asking list |
| `ParkingLotBugWrongCar` | bug in M, seen only by H's claims | the lot answers the car at the front of the lane but removes the one at the back (`removeLast()`) |
| `ParkingLotBugGhostDeparture` | bug in H that the split misses | `leave` is guarded by `!asking.contains(car)` instead of `inside.contains(car)`, so the gate sends `depart` for a car that never got in |
| `ParkingLotHoldsNeverOverfull` | must hold | the gate claims `neverMoreCarsThanBays` (true: its inside set is always a subset of the lot's parked cars) |

## Measured (release, this container, shared CPUs)

M side: the literal DESIGN.md harness stops (outcome `.stopped`) once it sets a refused `depart` aside: nothing can
run, and the lot's process has not finished. So the M side decides nothing in any of these rows. With one more
harness action that changes nothing (`Systems/HarnessAfterRefusal`), the lot's side holds: 374 states, 0.12 s.

| System / variant | Full | H side (`EntryGateWithLotControllerStandIn`) | M side (`LotControllerHarness`) | Split verdict by DESIGN.md | Equals full? |
| --- | --- | --- | --- | --- | --- |
| ParkingLot | held, 376 states, 0.22 s | held, 230 states, 0.15 s | stopped, 16 states, 0.15 s | safety of H held (split); `everyArrivalIsAnswered` full (lost guard); the lot's claims undecided (harness stops) | yes for what the split decides |
| BugGateForgets | violated `askingIsNotInside`, 410 states, 0.16 s | violated `askingIsNotInside`, 378 states, 0.16 s | stopped, 16 states | violated (replayed: the H-side run is a run of the system) | yes |
| BugWrongCar | violated `NoUnacceptedMessage`, 195 states, 0.12 s; `answersOnlyForAskers` alone: violated (30 states with swaps) | violated `NoUnacceptedMessage`, 136 states, 0.12 s; `answersOnlyForAskers` alone: violated, 136 states | stopped, 16 states | violated (replayed: the same refusal of a second `arrive` for a car the lot kept in its lane) | yes |
| BugGhostDeparture | violated `NoUnacceptedMessage`, 4 states, 0.05 s | **held**, 230 states, 0.16 s | stopped, 16 states (with `afterRefusal`: the refused `depart` is set aside) | **held** (no H-side finding; the lot's side sets the message aside) | **no: a false held** |
| HoldsNeverOverfull | held, 376 states, 0.25 s | violated `neverMoreCarsThanBays`, 230 states, 0.14 s (spurious: the stand-in says `enter` three times) | stopped, 16 states | held (replay fails, checked in full) | yes, by the full fallback |

## The hole `ParkingLotBugGhostDeparture` shows

DESIGN.md's soundness step (2) says: if H never sends a message the stand-in refuses, it never sends one M refuses,
"same guards, same kept values". That holds only for guards the stand-in keeps. A `#when` of an action that reads a
dropped field is removed, so the stand-in takes messages `M` refuses, and the harness sets them aside without a
finding. A refusal is visible to the neighbour (its message waits for good), so a guard of an action is something
that leaves `M`: either keep the fields such a guard reads, or check `NoUnacceptedMessage` for that action in full.
