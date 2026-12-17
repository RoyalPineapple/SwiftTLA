import ProjectDescription
import ProjectDescriptionHelpers

let buildCheck = Target.target(
    name: "TicketOfficeBuildCheck",
    destinations: .macOS,
    product: .commandLineTool,
    bundleId: "io.github.royalpineapple.swifttla.examples.ticket-office.check",
    deploymentTargets: .macOS("14.0"),
    infoPlist: nil,
    sources: ["../../Sources/TicketOfficeBuildCheck/**"],
    scripts: [.post(script: #"""
        set -eu
        # Xcode signs the linked command after this phase. Run an ad-hoc signed
        # copy so the normal signing step still owns the original product.
        stage=$(mktemp -d "$TARGET_TEMP_DIR/check.XXXXXXXX")
        trap 'rm -rf "$stage"' EXIT
        host="$stage/$EXECUTABLE_NAME"
        cp "$TARGET_BUILD_DIR/$EXECUTABLE_PATH" "$host"
        /usr/bin/codesign --sign - --force "$host"
        # Xcode normalizes Boolean build settings, while CLI overrides may keep their spelling.
        boolean() {
            case "$2" in
                YES|yes|TRUE|true|1) echo true ;;
                NO|no|FALSE|false|0) echo false ;;
                *) echo "error: Invalid $1 setting" >&2; return 2 ;;
            esac
        }
        reserve=$(boolean TICKET_CHECK_RESERVE_FIRST "$TICKET_CHECK_RESERVE_FIRST")
        fresh=$(boolean TICKET_CHECK_FRESH "${TICKET_CHECK_FRESH:-NO}")
        set -- --host "$host" \
            --reserve-first "$reserve" --property "$TICKET_CHECK_PROPERTY" \
            --expect "$TICKET_CHECK_EXPECT" --maximum-states "$TICKET_CHECK_MAXIMUM_STATES" \
            --timeout "$TICKET_CHECK_TIMEOUT" --comparison "$TICKET_CHECK_COMPARISON" \
            --policy "$TICKET_CHECK_POLICY" --tool-version "xcode=$XCODE_VERSION_ACTUAL" \
            --tool-version "swift=$(xcrun swift --version 2>&1)" --tool-version "sdk=$SDK_VERSION"
        if [ -n "${TICKET_CHECK_MANIFEST:-}${TICKET_CHECK_CACHE:-}" ]; then
            set -- "$@" --manifest "${TICKET_CHECK_MANIFEST:?Missing input manifest}" \
                --cache "${TICKET_CHECK_CACHE:?Missing cache directory}"
        fi
        if [ "$fresh" = true ]; then set -- "$@" --fresh; fi
        /usr/bin/env python3 "$SRCROOT/../../Tools/run-ticket-office-build-check.py" "$@"
        """#, name: "Check Ticket Office", basedOnDependencyAnalysis: false)],
    dependencies: [.package(product: "TicketOfficeCheckCommand")],
    settings: .settings(base: [
        "SWIFT_VERSION": "5.0",
        "ENABLE_USER_SCRIPT_SANDBOXING": "NO",
        "TICKET_CHECK_RESERVE_FIRST": "true",
        "TICKET_CHECK_PROPERTY": "oneSeat",
        "TICKET_CHECK_EXPECT": "satisfied",
        "TICKET_CHECK_MAXIMUM_STATES": "32",
        "TICKET_CHECK_TIMEOUT": "15",
        "TICKET_CHECK_COMPARISON": "exact",
        "TICKET_CHECK_POLICY": "warn"
    ])
)

let project = Project.exampleApp(
    "TicketOffice", displayName: "Ticket Office", identifier: "ticket-office",
    sources: "TicketOfficeExample", library: "TicketBooking",
    extraTargets: [buildCheck],
    schemes: [
        .scheme(name: "TicketOffice", buildAction: .buildAction(targets: ["TicketOffice"]),
            runAction: .runAction(executable: .executable("TicketOffice"))),
        .scheme(name: "TicketOfficeBuildCheck", buildAction: .buildAction(targets: ["TicketOffice", "TicketOfficeBuildCheck"]))
    ]
)
