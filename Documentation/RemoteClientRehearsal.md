# Rehearse SwiftPM installation from a remote commit

Use the full SHA of the published SwiftTLA candidate. SwiftTLA tag `0.1.0`
at `610283d` predates the checking report API exercised here.
TLAPlusSyntax has a separate version history.

The rehearsal assembles a standalone package from the accessory reset
example's tracked Swift files at the selected revision. SwiftPM fetches
SwiftTLA from GitHub by that same revision. The test target builds the
shared reset policy, the host macro that registers it, and the generated
paired machine.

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
Use runners without SwiftPM mirrors or Git URL rewrites. Review the macro
source before approving a trust prompt in Xcode. Use the normal validation
settings.

On hosted or disposable runners, prepare the package as above and resolve
from the new client directory.

```bash
cd "$client"
swift --version
swift package resolve
python3 "$repo/scripts/prepare-remote-client.py" --verify "$revision" "$client"
```

Run the portable test suite on macOS.

```bash
swift test -j 1 --disable-automatic-resolution --filter AccessoryResetPairTests
```

Run the same suite on Ubuntu with the repository's hosted resource monitor.

```bash
bash "$repo/scripts/run-with-swift-resource-monitor.sh" \
    swift test -j 3 --disable-automatic-resolution --filter AccessoryResetPairTests
```

On the development Mac, the repository's `local-validation.sh swiftpm-test`
targets the product package and its cache. Use the hosted SwiftPM route for
the standalone package. For a guarded local Xcode diagnostic, prepare a
fresh directory named `AccessoryResetClient` under the development worktree
and run the existing `xcode-test AccessoryResetClientTests/AccessoryResetPairTests`
mode from that directory. This uses the shared host lock and private
DerivedData.

## What to retain

Record `Package.resolved`, the verified commit, the toolchain and test log
for each runner. The lockfile verifier checks the SwiftTLA remote URL and
revision and requires HTTPS Git pins. Reverify after the test. Keep the
lockfile with the matching client manifest to reproduce the transitive
versions selected by the run.

`testMissingResetNoticeReplaysAndInstallingItRepairsThePair` must run and
pass. It checks the missing reset notice from the machine's current
snapshot, replays the violation through the generated machine's public
actions, compares the complete snapshot with the checked replay, and checks
again after installing the notice. The test also exercises installing the
notice after the failure. The suite's rollback test checks that a refused
synchronized action leaves both participants and their queues untouched.

The rehearsal covers the paired Swift machine and native checking. The iOS
app and formal export are separate exercises. Formal export uses the
`SwiftTLANativeCompiler` product in tooling. Running TLC against its output
also requires the separately pinned Java and TLC tools.
