# Rehearse SwiftPM installation from a remote commit

Use the full SHA of the published SwiftTLA candidate. SwiftTLA tag `0.1.0`
at `610283d` predates the checking report API exercised here.
TLAPlusSyntax has a separate version history.

The rehearsal assembles a standalone package from the accessory reset
example's tracked Swift files at the selected revision. SwiftPM fetches
SwiftTLA from GitHub by that same revision. The test target builds the
shared reset policy, the host macro that registers it, and the generated
paired machine.

## Hosted rehearsal

Run the CI workflow manually on the candidate branch with `remote_clients`
enabled. Its macOS and Ubuntu jobs each assemble the external client in an
empty directory and resolve the selected Git SHA from the public remote.
Each job runs the accessory tests and Ticket Office walkthrough in Release,
checks the actual SwiftTLA checkout and lockfile before and after execution,
and retains the manifest, toolchain, logs, and formal exports for 14 days.
Enable `remote_clients_swift_62` to add the Swift 6.2 macOS job to the same run
alongside the current toolchains. Record the exact SHA and workflow attempt.
The [iOS rehearsal](../Examples/DraftSaveiOS/README.md) uses a separate app and
Xcode.

## Prepare the client

Check out the published candidate in the SwiftTLA repository. The following
commands only prepare files. Use Python 3 and Git from the repository root.

```bash
set -euo pipefail
repo="$(pwd -P)"
revision="$(git rev-parse HEAD)"
client_parent="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-rehearsal.XXXXXX")"
client="$client_parent/AccessoryResetClient"
python3 "$repo/scripts/prepare-remote-client.py" "$revision" "$client"
```

The script prints the full SHA and writes the copyable dependency declaration
to the new `Package.swift`. An ordinary feature target imports the
`SwiftTLA` and `SwiftTLAMacros` products. This example additionally uses
`SwiftTLADeclarations` in the shared policy and `SwiftTLAModelExpansion`
in the custom macro host. The same package also includes the Ticket Office walkthrough, copied with its source and license from the candidate. It shares the dependency build for qualification. The [first-use walkthrough](TicketOfficeWalkthrough.md) shows how to install it in a blank package.

## Resolve and test

Use a Swift 6.2 or newer toolchain on macOS and Ubuntu. SwiftTLA's linked-library protocols use `SendableMetatype`, introduced in Swift 6.2. The accessory client's manifest format is Swift Tools 5.9 and its targets use Swift 5 language mode. The [isolation clients](../Tests/Fixtures/IsolationClients/README.md) exercise Swift 6 language mode separately. Record the actual compiler and, on macOS, the selected Xcode and SDK. [Swift Evolution SE-0470](https://github.com/swiftlang/swift-evolution/blob/main/proposals/0470-isolated-conformances.md)
Use runners without SwiftPM mirrors or Git URL rewrites. Xcode has its own
plugin trust check for remote dependencies. Review the macro source before
approving it and keep macro validation enabled.

Prepare the package as above and resolve from the new client directory.

```bash
cd "$client"
swift --version
swift package resolve
python3 "$repo/scripts/prepare-remote-client.py" --verify "$revision" "$client"
```

For a focused Debug diagnosis on a hosted macOS runner, run the portable test suite.

```bash
swift test -j 1 --disable-automatic-resolution --filter AccessoryResetPairTests
```

Run the same suite on Ubuntu with the repository's hosted resource monitor.

```bash
bash "$repo/scripts/run-with-swift-resource-monitor.sh" \
    swift test -j 3 --disable-automatic-resolution --filter AccessoryResetPairTests
```

On the development Mac, initialize Git in the fresh, resolved client so the
guard uses a separate product cache. Run the wrapper from that client with the
absolute path to the SwiftTLA checkout.

```bash
cd "$client"
git init -q
git add -- Package.swift Package.resolved Sources Tests
"$repo/scripts/local-validation.sh" swiftpm-test AccessoryResetPairTests 4
```

## What to retain

Record `Package.resolved`, the verified commit, the toolchain and test log
for each runner. The lockfile verifier checks the SwiftTLA remote URL and
revision and requires HTTPS Git pins. Reverify after the test. Keep the
lockfile with the matching client manifest to reproduce the transitive
versions selected by the run.

`testMissingResetNoticeReplaysAndInstallingItRepairsThePair` must run and
pass. It checks the missing reset notice from the machine's current
snapshot and replays the recorded interleaving through its public dispatch.
It sends the settled application actions separately and compares their
complete endpoint with the replay. The test rechecks after installing the
notice and also exercises installing it after the failure. The intermediate-state test observes a queued notice before delivery and checks the settled endpoint. The suite's rollback
test checks that a refused synchronized action leaves both participants and
their queues untouched.

The rehearsal covers the paired Swift machine and native checking. The iOS
app and formal export are separate exercises. Formal export uses the
`SwiftTLANativeCompiler` product in tooling. Running TLC against its output
also requires the separately pinned Java and TLC tools.

## Qualify a Release build

Use fresh macOS and Ubuntu runners and the same published candidate SHA in each row. Exercise the minimum Swift 6.2 toolchain and the current toolchain separately. Set job count according to the runner and retain the actual compiler version and target triple for each run. Run the independent [iOS rehearsal](../Examples/DraftSaveiOS/README.md) using the same published SHA and `xcodebuild`.

| Client | What to require |
| --- | --- |
| AccessoryResetClient | All three accessory tests and the `TicketOfficeWalkthrough` executable in Release. The fixture uses Swift 5 language mode and directly pins SwiftSyntax `602.0.0` to compile its own host macro next to SwiftTLA. Retain the single shared SwiftSyntax pin and both Ticket Office export directories. |
| IsolationClients | `checksAndSendsFromMainActor`, `checksAndSendsFromDetachedTask` and `connectedDeliveryKeepsOrderAndAcceptsAnExternalReading` in Release, first in Swift 6 nonisolated mode and then with default MainActor isolation. |
| GeneratedMachineDocumentation | `generatedExportMatchesGuide` and `clockSafetySelection` in Release. These exercise the separate `SwiftTLANativeCompiler` source export and a rejected selection as well as a configured result. |

The preparer copies each client's authored sources and license from the exact selected revision. Set `SWIFTTLA_PACKAGE_REVISION` for both resolution and testing when using the isolation and export fixtures. Keep the two isolation-mode copies separate so each gets its own compiled targets and test result.

```bash
# Run from the qualification checkout. Set jobs=1 on macOS and jobs=3 on Ubuntu.
set -euo pipefail
repo="$(pwd -P)"
export SWIFTTLA_PACKAGE_REVISION="$(git rev-parse HEAD)"
unset SWIFTTLA_PACKAGE_PATH SWIFTTLA_ISOLATION_CONTROL SWIFTTLA_UPSTREAM_EXAMPLES
client_parent="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-release.XXXXXX")"
python3 "$repo/scripts/prepare-remote-client.py" "$SWIFTTLA_PACKAGE_REVISION" "$client_parent/accessory"
python3 "$repo/scripts/prepare-remote-client.py" --fixture isolation "$SWIFTTLA_PACKAGE_REVISION" "$client_parent/nonisolated"
python3 "$repo/scripts/prepare-remote-client.py" --fixture isolation "$SWIFTTLA_PACKAGE_REVISION" "$client_parent/main-actor"
python3 "$repo/scripts/prepare-remote-client.py" --fixture export "$SWIFTTLA_PACKAGE_REVISION" "$client_parent/export"
```

In each disposable client directory run the following on the selected hosted runner. For each isolation copy set `SWIFTTLA_ISOLATION_MODE` to its directory name. Use `AccessoryResetPairTests` as the accessory filter, `checksAndSendsFromMainActor|checksAndSendsFromDetachedTask|connectedDeliveryKeepsOrderAndAcceptsAnExternalReading` as the isolation filter, and `generatedExportMatchesGuide|clockSafetySelection` as the export filter. Inspect the retained log for all named cases, since SwiftPM can succeed with an empty selection.

```bash
swift --version
swift -print-target-info
swift package resolve
python3 "$repo/scripts/prepare-remote-client.py" --verify --checkout .build/checkouts/SwiftTLA \
    "$SWIFTTLA_PACKAGE_REVISION" .
cp Package.resolved Package-before.resolved
swift package show-dependencies --format json > dependencies.json
swift test --configuration release -j "$jobs" --disable-automatic-resolution --filter "$filter" 2>&1 | tee release.log
```

Run the walkthrough as well from the accessory package, retaining its report and `TicketOfficeExports`.

```bash
swift run --configuration release -j "$jobs" --disable-automatic-resolution TicketOfficeWalkthrough 2>&1 | tee ticket-office-release.log
```

After the final command in each package, check the same lock and clean Git checkout again.

```bash
python3 "$repo/scripts/prepare-remote-client.py" --verify --checkout .build/checkouts/SwiftTLA \
    --unchanged-lockfile Package-before.resolved "$SWIFTTLA_PACKAGE_REVISION" .
```

Wrap the Ubuntu build and test commands with `scripts/run-with-swift-resource-monitor.sh`, as in the hosted example above. Record cold resolution separately from clean Release compilation and warm recompilation after one client edit. Retain the lock, dependency graph, logs and linked client image. A macro is a build-host executable. For application footprint, inspect which dependencies enter the linked client image and report its on-disk size separately from any test runner, tool or macro binary. Match host, toolchain, dependency lock, job count and cache conditions before comparing costs.

## Rehearse a migration from SwiftTLA 0.1.0

Use the historical tag and the published candidate to prepare isolated versions
of one external clock feature. Each client copies the README clock model from
its own SwiftTLA commit and depends on those two app products through remote
SwiftPM. Both tests start at 23:59:59, send `.tick` and require midnight. The
prior test uses the flat `ClockModel.makeMachine` and reads `transition.after`.
The current test uses `ClockModel.Machine.makeMachine` and reads the committed
`clock.state` after sending. Inspect the two model sources for the matching
DSL migration from `scope.sharedVar` to authored fields on `State`.

From a checkout of the published candidate, ensure the original `0.1.0` tag
is available locally. Use runners without package mirrors or URL rewrites.
The preparer checks that the tag points to the documented commit and copies
each source from Git. It does not change the original source or manifest.

```bash
set -euo pipefail
repo="$(pwd -P)"
revision="$(git rev-parse HEAD)"
prior=610283d522ee7fc42a8bad3a7c8397cdfdebac87
migration_parent="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-clock-migration.XXXXXX")"
migration="$migration_parent/ClockMigration"
python3 "$repo/scripts/prepare-client-migration.py" "$revision" "$migration"
diff -u "$migration/Prior/Tests/ClockMigrationTests/ClockMigrationTests.swift" \
    "$migration/Current/Tests/ClockMigrationTests/ClockMigrationTests.swift" || test "$?" -eq 1
```

On the development Mac, run each resolved client through the guarded route.

```bash
for version in Prior Current; do
    expected="$revision"
    if [ "$version" = Prior ]; then expected="$prior"; fi
    (
        cd "$migration/$version"
        swift --version
        swift package resolve
        python3 "$repo/scripts/prepare-remote-client.py" --verify "$expected" .
        git init -q
        git add -- Package.swift Package.resolved Sources Tests
        "$repo/scripts/local-validation.sh" swiftpm-test ClockMigrationTests 4
        python3 "$repo/scripts/prepare-remote-client.py" --verify "$expected" .
    )
done
```

Record each manifest, lockfile, compiler version and actual test result. The
historical release documented Xcode 16.4 and SwiftSyntax 600. Record the
toolchain separately if the prior release needs its original compiler. This
test covers the source and public transition API for one clock. Persisted
model state, platform integration and any APIs used by a different feature
need their own migration tests. See [the migration guide](Adoption.md#migrate-and-troubleshoot).

## Install and remove the Draft Save pilot

From a checkout of the published revision, prepare a dependency-free
SwiftPM client and a separate overlay. The preparer copies the actual reducer,
feature boundary, model and tests from Git. The overlay adds a remote SwiftTLA
pin, a shadow model and the shadow test. The original feature keeps the sole
call to the fake transport.

```bash
set -euo pipefail
repo="$(pwd -P)"
revision="$(git rev-parse HEAD)"
rehearsal="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-shadow.XXXXXX")/rehearsal"
python3 "$repo/scripts/prepare-draft-save-pilot.py" "$revision" "$rehearsal"
cd "$rehearsal/DraftSavePilot"
git init -q
git add -- Package.swift Sources Tests
git -c user.name='Draft Save rehearsal' -c user.email='rehearsal@example.invalid' \
    commit -qm 'Keep the original reducer and regression'
```

On macOS, use the Xcode guard for the dependency-free baseline.

```bash
"$repo/scripts/local-validation.sh" xcode-test PlainDraftReducerTests \
    2>&1 | tee "$rehearsal/plain-before.log"
```

Install only the overlay files. Run the resolver as a separate step, retain
the lockfile and record the patch and footprint before testing. The verifier
compares the manifest and copied sources with the selected commit and checks
the resolved pin. A surviving lockfile cannot substitute for matching inputs.

```bash
cp "$rehearsal/Pilot/Package.swift" Package.swift
cp -R "$rehearsal/Pilot/Sources/GeneratedMachineDocumentation" Sources/
cp "$rehearsal/Pilot/Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift" Tests/PlainDraftReducerTests/
git add -- Package.swift Sources/GeneratedMachineDocumentation Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift
git diff --cached --exit-code -- Sources/PlainDraftReducer Tests/PlainDraftReducerTests/PlainDraftReducerTests.swift
git diff --cached --stat | tee "$rehearsal/install.stat"
git diff --cached > "$rehearsal/install.patch"
swift --version | tee "$rehearsal/swift-version.txt"
swift package resolve
python3 "$repo/scripts/prepare-draft-save-pilot.py" --verify-installed "$revision" .
cp Package.resolved "$rehearsal/Pilot.Package.resolved"
"$repo/scripts/local-validation.sh" swiftpm-test 'PlainDraftReducerTests|DraftSaveShadowTests' 4 \
    2>&1 | tee "$rehearsal/pilot.log"
python3 "$repo/scripts/prepare-draft-save-pilot.py" --verify-installed "$revision" .
```

Retain the passing log and both pilot observations. The matching shadow and
the seeded wrong revision must each record two authoritative writes. The test
asserts the exact two request and revision pairs delivered through the
original feature. The seeded case must report a divergence at event 4 even
though both sides agree on the presentation state.

Remove the overlay from this disposable checkout. Save the reverse patch,
restore the original package and rerun its ordinary regression.

```bash
git diff --cached -R > "$rehearsal/remove.patch"
git restore --source=HEAD --staged --worktree -- Package.swift \
    Sources/GeneratedMachineDocumentation Tests/PlainDraftReducerTests/DraftSaveShadowTests.swift
rm Package.resolved
python3 "$repo/scripts/prepare-draft-save-pilot.py" --verify-removed "$revision" .
"$repo/scripts/local-validation.sh" xcode-test PlainDraftReducerTests \
    2>&1 | tee "$rehearsal/plain-after.log"
```

In a disposable Ubuntu runner, use the repository's [resource monitor](../scripts/run-with-swift-resource-monitor.sh)
with `swift test -j 1 --configuration debug --disable-automatic-resolution -Xswiftc -assert-config -Xswiftc Debug -Xswiftc -warnings-as-errors`
in place of each guarded macOS test invocation. Add `--filter` with the same
test suite names. Record actual edit and review time separately if someone
performs the exercise. The patches describe this sample's footprint.
