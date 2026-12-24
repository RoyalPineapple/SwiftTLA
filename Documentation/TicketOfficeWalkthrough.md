# Find a double booking in Ticket Office

Start with the same [model](../Demo/ApplePlatformDemo/Sources/TicketBooking/TicketOffice.swift)
and [purchase actor](../Demo/ApplePlatformDemo/Sources/TicketBooking/TicketPurchaseSession.swift)
used by the macOS example. This walkthrough runs them in a blank Swift package.
For your first SwiftTLA model, read the [authoring guide](AuthoringGuide.md), then [Getting started](GettingStarted.md).

## Install in a blank package

Use Swift 6.2 or newer on macOS 14 or newer or Ubuntu. From a SwiftTLA checkout
of the published revision you want to try, create a fresh client. The walkthrough
and example sources come from that checkout's commit. SwiftPM fetches SwiftTLA
from GitHub at the same commit.

```sh
revision=$(git rev-parse HEAD)
client=$(mktemp -d)
mkdir -p "$client/Sources/TicketOfficeWalkthrough" "$client/Tests/TicketOfficeWalkthroughTests"
git archive "$revision" LICENSE \
  Demo/ApplePlatformDemo/Sources/TicketBooking/TicketOffice.swift \
  Demo/ApplePlatformDemo/Sources/TicketBooking/TicketPurchaseSession.swift \
  Demo/ApplePlatformDemo/Sources/TicketBooking/TicketOfficeDemo.swift \
  Tests/Fixtures/TicketOfficeWalkthrough/DoubleBookingWalkthrough.swift |
  tar -x -C "$client"
mv "$client"/Demo/ApplePlatformDemo/Sources/TicketBooking/*.swift \
   "$client/Sources/TicketOfficeWalkthrough/"
mv "$client"/Tests/Fixtures/TicketOfficeWalkthrough/*.swift \
   "$client/Tests/TicketOfficeWalkthroughTests/"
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
        .target(name: "TicketOfficeWalkthrough", dependencies: [
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLAMacros", package: "SwiftTLA")
        ], swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
        plugins: [.plugin(name: "SwiftTLAGate", package: "SwiftTLA")]),
        .testTarget(name: "TicketOfficeWalkthroughTests", dependencies: [
            "TicketOfficeWalkthrough",
            .product(name: "SwiftTLA", package: "SwiftTLA"),
            .product(name: "SwiftTLATesting", package: "SwiftTLA")
        ])
    ],
    swiftLanguageModes: [.v5]
)
EOF_PACKAGE
swift package resolve
swift test
```

The example uses Swift 5 language mode on the Swift 6.2 toolchain, like the app.
The first two products supply the model and generated machine. `SwiftTLATesting`
gives the test `#check`. The check needs no Java installation or
payment service.

## Follow the checker into the actor

`#check` starts from the empty office and tries purchases, approvals and
declines for Alice (buyer 1) and Bob (buyer 2) in every order. It checks the
model's one claim, `oneSeat`: at most one buyer holds a confirmed booking. The
search stops at a finding or at 32 states. The office has no process, so a
state where no step can run, such as a sold seat, is no finding.

Read the printed report from the outcome, `.violated("oneSeat")`, to the last
step of its trace. Both buyers start before the first approval. The test sends
the trace's actions through public `send`, then sends them to a fresh purchase
actor. A second test lets Bob complete his purchase while Alice's authorization
awaits a reply. Both end with two owners of the same seat.

## Hold the seat before payment

Find the guard in `begin`:

```swift
try #when(!reserveFirst || pending.isEmpty, "Another buyer holds the reservation")
```

With `reserveFirst: true`, checking for a hold and creating it happen in the
same actor step. The third test checks that configuration. Expect the outcome
`.held`, five distinct states and six transitions, with `oneSeat` held. The
live actor now refuses the second `begin` without changing the existing hold.
The first buyer can still approve. These results cover the two modeled buyers
and payment outcomes. Authorization behavior or services outside the model have
their own contracts.

Try a regular authoring mistake. Change `booked.count` to
`bookd.count` in `TicketOffice.swift` and rerun `swift test`. The build
should flag the unrecognized field at the invariant. Restore `booked` and run
again.

## Next

Open the [macOS Ticket Office app](../Demo/ApplePlatformDemo/README.md#ticket-office)
to drive the same actor through the UI. For different models, try
[Camera](SwiftTLAInPractice.md#camera), [Sorted Merge](SwiftTLAInPractice.md#sorted-merge), or
[Dijkstra](SwiftTLAInPractice.md#dijkstra).
