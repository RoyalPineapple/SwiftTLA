# HarnessAfterRefusal (not golden output)

A proposed amendment to DESIGN.md's harness, measured, not a split of its own.

DESIGN.md's `setAsideRefused()` sets `senderBrokeAGuard`, after which no harness action can run. When the member
has a process that is waiting at a `#when` (every member here: `while true { try await step() }`), the checker reports
that state as a stop (`.stopped`: "a process has not finished and no step is possible"), ends the search there and
leaves every claim undetermined. That happens on the M side of ParkingLot (16 states), LibraryDesk (65) and
Thermostat (15) and all their variants. (SmallDeli and BankVault never get there: their member's process runs
whenever the guarded field is non-empty, and an owned member's process blocks the harness's inputs, so the guard
never fails at a delivery.)

The amendment: one more action that changes nothing once a refused message is set aside.

```swift
@Action mutating func afterRefusal() throws {
    try #when(senderBrokeAGuard)
}
```

(Removing the refused message instead of stopping also works and holds here: the lot's side then reaches 320 states.
It explores runs the real system does not have, which is sound for the member's safety claims, but `NoUnacceptedMessage`
must then be proved on H's side, which DESIGN.md already requires.)

| Harness | Outcome |
| --- | --- |
| `LotControllerHarnessAfterRefusal` (ParkingLot) | held, 374 states, 0.12 s |
| `CatalogueHarnessAfterRefusal` (LibraryDesk) | held, 2044 states, 0.50 s |
| `FurnaceHarnessAfterRefusal` (Thermostat) | held, 80 states, 0.12 s |
| `VentingFurnaceHarnessAfterRefusal` (ThermostatBugEagerVent's furnace) | held, 76 states, 0.12 s: misses the bug the full check finds (`furnace.warmthInRange`), DESIGN.md hole (3) |
