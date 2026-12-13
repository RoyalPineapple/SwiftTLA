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
Each job requires all three accessory tests, compares the checkout and
lockfile before and after the test, and retains the manifest, dependency
resolution, toolchain and results for 14 days. Record the workflow attempt
and revision before relying on the result. The [iOS rehearsal](../Examples/DraftSaveiOS/README.md)
uses a separate app and Xcode.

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
in the custom macro host.

## Resolve and test

Use fresh macOS and Ubuntu runners with a Swift toolchain that supports the
project's SwiftSyntax 602 dependency. The manifest declares tools version
5.9, the default Swift 5 language mode and macOS 14 as its deployment target.
Record the actual toolchain and, on macOS, the selected Xcode and SDK.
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

Run the portable test suite on a hosted macOS runner.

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
