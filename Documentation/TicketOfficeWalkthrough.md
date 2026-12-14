# Find a double booking in Ticket Office

Start with the same [model](../Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift)
and [purchase actor](../Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift)
used by the macOS example. This walkthrough runs them in a blank Swift package.
For your first SwiftTLA model, see [Getting started](GettingStarted.md).

## Install in a blank package

Use Swift 6.2 or newer on macOS 14 or newer or Ubuntu. From a SwiftTLA checkout
of the published revision you want to try, create a fresh client. The walkthrough
and example sources come from that checkout's commit. SwiftPM fetches SwiftTLA
from GitHub at the same commit.

```sh
revision=$(git rev-parse HEAD)
client=$(mktemp -d)
mkdir -p "$client/Sources/TicketOfficeWalkthrough"
git archive "$revision" LICENSE \
  Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOffice.swift \
  Examples/ApplePlatformExamples/Sources/TicketBooking/TicketPurchaseSession.swift \
  Examples/ApplePlatformExamples/Sources/TicketBooking/TicketOfficeDemo.swift \
  Tests/Fixtures/TicketOfficeWalkthrough/TicketOfficeWalkthrough.swift |
  tar -x -C "$client"
mv "$client"/Examples/ApplePlatformExamples/Sources/TicketBooking/*.swift \
   "$client"/Tests/Fixtures/TicketOfficeWalkthrough/*.swift \
   "$client/Sources/TicketOfficeWalkthrough/"
cd "$client"

cat > Package.swift <<EOF_PACKAGE
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "TicketOfficeWalkthrough",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/RoyalPineapple/SwiftTLA.git", revision: "$revision")
    ],
    targets: [
        .executableTarget(name: "TicketOfficeWalkthrough", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA"),
            .product(name: "SwiftTLANativeCompiler", package: "SwiftTLA")
        ])
    ],
    swiftLanguageModes: [.v5]
)
EOF_PACKAGE
swift package resolve
swift run TicketOfficeWalkthrough
```

The example uses Swift 5 language mode on the Swift 6.2 toolchain, like the app.
The first two products supply the model and generated machine. The third is
used for formal export at the end of the run. The native check and replay
need no Java installation or payment service.

## Follow the checker into the actor

The checker starts with an empty office and explores complete snapshots. It
tries purchases, approvals and declines for Alice (buyer 1) and Bob (buyer 2).
The selected invariant, `oneSeat`, says at most one buyer can hold a confirmed
booking. The check stops on a counterexample, on exhaustion, or at 32 states.
Deadlock checking is off because a sold seat can legitimately be terminal.

Read the first report from the starting snapshot to the violation. Both buyers
start before the first approval. Follow the printed source location to
`Invariant("oneSeat")` in your copy of `TicketOffice.swift`. The client replays
the recorded actions through public `send`, comparing complete snapshots with
the witness. It then sends the same actions to a fresh purchase actor. A second
exercise lets Bob complete his purchase while Alice's authorization awaits a
reply. Both end with two owners of the same seat.

## Hold the seat before payment

Find the guard in `begin`:

```swift
Guard(!config.reserveFirst || state.pending.isEmpty)
```

With `reserveFirst: true`, checking for a hold and creating it happen in the
same actor step. The client reruns the same check with that configuration.
Expect five distinct states, six transitions and an exhausted search with
`oneSeat` satisfied. The live actor now refuses the second `begin` without
changing the existing hold. The first buyer can still approve. These results
cover the two modeled buyers and payment outcomes. Authorization behavior or
services outside the model have their own contracts.

Try a regular authoring mistake. Change `state.booked.count` to
`state.bookd.count` in `TicketOffice.swift` and rerun `swift run`. The build
should flag the unrecognized field at the invariant. Restore `booked` and run
again.

## Inspect the formal inputs

Open `TicketOfficeExports/without-reservation` and
`TicketOfficeExports/with-reservation` under the client directory. Each contains
the compiler's emitted module, any emitted dependencies and its selected CFG.
Compare the `reserveFirst` binding and the selection of `oneSeat`. You can give
each module and its matching configuration to TLC independently. The command
above runs the Swift checker and exports the formal inputs.

Open the [macOS Ticket Office app](../Examples/ApplePlatformExamples/README.md#ticket-office)
to drive the same actor through the UI. For different models, try
[Camera](SwiftTLAInPractice.md#camera), [Sorted Merge](SwiftTLAInPractice.md#sorted-merge), or
[Dijkstra](SwiftTLAInPractice.md#dijkstra).
