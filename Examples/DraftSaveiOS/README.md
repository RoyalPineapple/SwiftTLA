# Rehearse the iOS client from a remote SwiftTLA commit

Select a published commit containing the Draft Save example, direct public
replay and `NativeCheckReport.Coverage.oneLineSummary`. The app uses that
commit as its exact remote SwiftTLA dependency. It copies the authored Draft
Save model, client, walkthrough and license into an independent app project. SwiftTLA `0.1.0` and the
pre-9S baseline lack APIs used by this rehearsal.

From the candidate checkout, use Git and Python 3 to prepare the project in a
new directory. Use Tuist 4.203.1, the version in the copied `mise.toml`. An installed executable at that version works in a fresh directory.

```bash
set -euo pipefail
repo="$(pwd -P)"
revision="$(git rev-parse HEAD)"
client_parent="$(mktemp -d "${TMPDIR:-/tmp}/swifttla-draft-save-ios.XXXXXX")"
client="$client_parent/DraftSaveDemo"
python3 "$repo/scripts/prepare-draft-save-ios.py" "$revision" "$client"
cd "$client"
test "$(tuist version)" = 4.203.1
mkdir Tuist
tuist generate --no-open
xcodebuild -resolvePackageDependencies -workspace DraftSaveDemo.xcworkspace -scheme DraftSaveDemo
python3 "$repo/scripts/prepare-remote-client.py" --verify "$revision" \
    "$client/DraftSaveDemo.xcworkspace/xcshareddata/swiftpm"
```

Open `DraftSaveDemo.xcworkspace` in Xcode. The project uses native SwiftPM integration and the
`SwiftTLA` and `SwiftTLAMacros` library products. Review the remote macro
source and approve the trust prompt in Xcode. Keep macro validation enabled.
[Tuist's native package integration](https://tuist.dev/en/docs/guides/features/projects/dependencies#xcodes-default-integration)

Run the app's UI tests from the prepared root using the checkout's guard.
Choose an available simulator from `xcrun simctl list devices available` and
paste its device identifier when prompted.

```bash
read -r -p 'iOS simulator UDID: ' simulator_udid
"$repo/scripts/local-validation.sh" draft-save-ios "$revision" "$simulator_udid"
```

The guard runs the `DraftSaveDemo` scheme's `DraftSaveDemoUITests` through
`xcodebuild`. It checks the remote revision in the workspace lockfile before
and after the tests, uses the checkout's Xcode capacity controls, and cleans
up its private DerivedData. Preserve the verification line for the actual
SwiftTLA checkout under `DerivedData/SourcePackages/checkouts/SwiftTLA` in the
successful run log. That checkout supplies the compiled package. Macro trust
and signing use the Xcode settings.

The project declares iOS 17 and Swift 5 language mode. Record the Xcode and
Swift versions, simulator OS and SDK, resolved SHA, and `Package.resolved`
before and after the app run. For an adoption measurement, capture package
resolution and a clean build separately. Record host macro and parser build
costs alongside the linked app size and link map. The target's declaration
of iOS 17 sets its minimum deployment version. Qualification on each
supported OS version requires a matching simulator or device test.

1. Select **Find and replay the defect**. The checker should discover that
   an old acknowledgment can show a saved badge while a newer edit is dirty.
   The app shows the search scope and the result of actual public replay.
2. Select **Check the repair**. The same finite search should exhaust and
   the old acknowledgment should leave the newer edit unsaved.
3. Open a draft, edit, save, edit again and acknowledge the first request.
   The repaired client should still show an unsaved edit. Save the newer
   revision and acknowledge that request to clear the badge.

The app's transport and journal are in memory. The standalone SwiftPM fixture
exercises restart, migration and outbox reconciliation separately. Formal
export belongs in a tooling client with `SwiftTLANativeCompiler`. Running TLC
also requires the separately pinned Java and TLC tools.

The test target opens the app, drives the check and replay from the UI,
confirms the repaired check exhausts, and verifies that the old acknowledgment
leaves the new edit dirty until the new request finishes.
