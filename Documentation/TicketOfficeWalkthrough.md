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
            .product(name: "SwiftTLACompiler", package: "SwiftTLA")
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
`@Invariant("oneSeat")` in your copy of `TicketOffice.swift`. The client replays
the recorded actions through public `send`, comparing complete snapshots with
the witness. It then sends the same actions to a fresh purchase actor. A second
exercise lets Bob complete his purchase while Alice's authorization awaits a
reply. Both end with two owners of the same seat.

## Hold the seat before payment

Find the guard in `begin`:

```swift
require(!reserveFirst || pending.isEmpty)
```

With `reserveFirst: true`, checking for a hold and creating it happen in the
same actor step. The client reruns the same check with that configuration.
Expect five distinct states, six transitions and an exhausted search with
`oneSeat` satisfied. The live actor now refuses the second `begin` without
changing the existing hold. The first buyer can still approve. These results
cover the two modeled buyers and payment outcomes. Authorization behavior or
services outside the model have their own contracts.

Try a regular authoring mistake. Change `booked.count` to
`bookd.count` in `TicketOffice.swift` and rerun `swift run`. The build
should flag the unrecognized field at the invariant. Restore `booked` and run
again.

## Make the check part of a build

In the [Ticket Office example](../Examples/ApplePlatformExamples/README.md#ticket-office), choose the
**TicketOfficeBuildCheck** scheme and build. The **TicketOffice** scheme builds the app without running a
search. The opt-in scheme also compiles a small macOS command-line tool that imports the app's `TicketBooking`
module. A post-link phase runs the tool with the chosen configuration and `oneSeat` expectation. It does not
invoke a build or run during macro expansion.

From the repository root on macOS, with the example's pinned Tuist on `PATH`, you can demonstrate both builds:

```sh
scripts/local-validation.sh ticket-office-xcode check TICKET_CHECK_RESERVE_FIRST=false
scripts/local-validation.sh ticket-office-xcode check TICKET_CHECK_RESERVE_FIRST=true TICKET_CHECK_POLICY=strict
```

The first command should fail at `oneSeat` in `TicketOffice.swift`. The diagnostic shows two `begin` actions
followed by two `approve` actions. The second requires exact completion, with the reservation guard enabled.
Both use the same two buyers, all legal initial states for the chosen configuration, complete snapshot identity,
exact comparison and no deadlock expectation.

`TICKET_CHECK_MAXIMUM_STATES=1` exercises the state limit. `TICKET_CHECK_TIMEOUT=0.000001` exercises the
supervisor's wall-clock deadline, in seconds, on the linked tool. Both warn by default. Each fails with
`TICKET_CHECK_POLICY=strict`. A timeout has no checker receipt. If the tool wrote anything other than
warnings before the deadline, such as a violation or a crash message, the build fails under either policy. An unexpected violation, unknown property, invalid configuration
or host failure also fails under either policy. An anticipated violation (`TICKET_CHECK_EXPECT=violated`) retains
the observed violation and replay in the receipt. This decisive result does not supply exact exploration
completion, so it warns by default.

### Run the same command after SwiftPM builds the tool

From the example package on SwiftPM-based CI, build the executable product **ticket-office-build-check**.
Use `swift build --show-bin-path` with the same configuration to find it. On a repository macOS checkout use the
[local validation guard](../AGENTS.md#host-safety) for that build:

```sh
host=$(scripts/local-validation.sh ticket-office-host)
example=Examples/ApplePlatformExamples
python3 "$example/Tools/run-ticket-office-build-check.py" --host "$host" \
  --tool-version "swift=$(swift --version)" --reserve-first true --policy strict
python3 "$example/Tools/check-ticket-office-build-client.py" --host "$host" \
  --tool-version "swift=$(swift --version)"
```

The command writes the receipt as JSON and sends build diagnostics to standard error. The second command runs
the broken and repaired configurations, invalid inputs, both incomplete policies, and the anticipated violation
against the built host. It also checks that a missing or terminated host fails the step. The example's
`TicketOfficeBuildCheckTests` XCTest suite
compares the same typed selection with the native report. The regular build and the run without a manifest make
no claim about reuse.

### Enable local reuse for a controlled build

The supervisor accepts `--manifest` and `--cache` (`TICKET_CHECK_MANIFEST` and `TICKET_CHECK_CACHE` in Xcode).
Leave them unset when the complete inputs are unknown. The manifest contains the `target`, ordered
`compilerFlags`, `files` keyed by stable role with absolute paths, and `environmentKeys`. Supply the actual
model and helper sources, build settings and dependency locks, linked sources and artifacts, macro and checker
inputs, and any relevant environment keys. Pass the real build tool versions with `--tool-version`. The cache
also binds the running tool and its loaded libraries. Xcode's dedicated check target can read the caller-supplied
local paths, so the script sandbox is off for that target.

Use `--fresh` (`TICKET_CHECK_FRESH=YES` in Xcode) to run even when a reusable result exists. Before it starts the
host, the supervisor withdraws every result in the named cache directory, because it cannot know the key of this
check yet. So a forced run that fails or stops leaves nothing to reuse, and other checks that share the directory
run again once. If the supervisor cannot withdraw a result or prepare the run, it fails the build under either
policy. Two cases are outside this guarantee. A command that fails before withdrawal, such as one with invalid
arguments or a directory that refuses deletion, can leave an earlier result. A separate run that is active at the
same time can still publish its own success.

A hit returns the original run ID and receipt. Only successful, exact, completed checks qualify. The host stages a new entry
and the supervisor publishes it after an on-time successful exit and a matching receipt. The harness's optional
`--manifest /absolute/path/to/inputs.json` runs a cold check, unchanged reuse, an edit outside the declared
inputs, forced refresh, truncation recovery, refused publication after staging, and a warm pass followed by the
broken configuration. It records
wall time and fresh or reused results for each invocation. Pass `--changed-host` and `--changed-manifest` as
well to test a separately built copy with the seat-hold guard removed and the same configured reservation.
The harness runs existing binaries. Build time and checker invocation time are measured separately.

### What a reused result does not prove

- **The manifest is complete.** The cache hashes the files you list. It cannot find one you left out.
- **The host was built from those files.** The key binds the running host's bytes and the listed sources
  separately. If the build system keeps a stale macro expansion, both the fresh and the reused check describe
  the old model. The external client's [build command](../Tests/Fixtures/BuildCheckClient/build.py) keeps its
  own build folder and deletes it whenever an input of its macro host changes. If such an input changes during
  a build, the command fails. It refuses a source directory that is a link, because it cannot list those files.
- **The entry is authentic.** Its checksum finds damage. Anyone who can write to the cache directory can also
  write a matching checksum, so keep the directory private to the build and run release validation fresh.
- **The tool versions are true.** The cache compares the versions the caller supplies.
- **The check is deterministic.** A model that reads an undeclared file, clock or service needs a fresh run.

### See the whole sequence

Two guarded commands build outside the checkout and stop at the first broken expectation:

```sh
scripts/local-validation.sh build-check-demo swiftpm 4
scripts/local-validation.sh build-check-demo xcode
```

The first copies the [external client](../Tests/Fixtures/BuildCheckClient/Package.swift), a Swift 6 package whose
model calls a seat policy in a second package. SwiftPM has no phase after linking, so the client's build command
runs the check and returns its exit status. The sequence builds with the check off, fails on a removed guard,
passes after the repair, reuses that result, rejects a capped search in strict mode, and fails again when only the
policy package changes. The second runs the Ticket Office schemes from a copy of the committed tree.

## Inspect the formal inputs

Open `TicketOfficeExports/without-reservation` and
`TicketOfficeExports/with-reservation` under the client directory. Each contains
the compiler's emitted module, any emitted dependencies and its selected CFG.
Compare the `reserveFirst` binding and the selection of `oneSeat`. You can give
each module and its matching configuration to TLC independently. `swift run TicketOfficeWalkthrough`
runs the Swift checker and writes these formal inputs.

Open the [macOS Ticket Office app](../Examples/ApplePlatformExamples/README.md#ticket-office)
to drive the same actor through the UI. For different models, try
[Camera](SwiftTLAInPractice.md#camera), [Sorted Merge](SwiftTLAInPractice.md#sorted-merge), or
[Dijkstra](SwiftTLAInPractice.md#dijkstra).
