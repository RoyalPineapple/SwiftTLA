import AccessoryPolicy
import Foundation
import SwiftTLA
import SwiftTLACompiler
import SwiftTLAStandardLibraries
import Testing
import UpstreamParity

/// The pinned TLC, run on a pair's exported TLA+, finds the states the generated pair finds.
///
/// Runs only where the pinned tools are installed: set FINITE_GRAPH_TOOL_ROOT.
struct PairedMachineTLCTests {
    @Test("TLC checks the exported pair and finds the same number of states", .enabled(if: pinnedTLCIsInstalled))
    func tlcFindsTheStatesTheGeneratedPairFinds() throws {
        // The pair's rule and the two built-in checks. The pair's reachability goals are left out: TLC stops
        // at the first goal it reaches, and this test counts the whole graph.
        let report = try LendingDesk.Machine.makeMachine().checkReport(
            properties: [.HeldBookNeedsOpenDesk, .NoUnacceptedMessage, .NoQueueOverfill],
            checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("the generated pair did not finish without a finding:\n\(report)")
            return
        }

        let rendered = try compiledFixture(LendingDesk.self, in: "PairedMachineCheckingFixtures.swift").render()
        let (distinct, stdout) = try pinnedTLCDistinctStates(rendered, id: "lending-desk-pair",
            checking: ["HeldBookNeedsOpenDesk", "NoUnacceptedMessage", "NoQueueOverfill"])
        #expect(distinct == graph.transitions.count, "TLC and the generated pair disagree on the state count\n\(stdout)")
        print("LendingDesk pair: generated \(graph.transitions.count) states, TLC \(distinct)")
    }

    @Test("The struct pair's typed payload wire has the same reachable state count in Swift and pinned TLC",
          .enabled(if: pinnedTLCIsInstalled))
    func structPairPayloadDelivery() throws {
        let report = try MeterAndLog.Machine.makeMachine().checkReport(
            properties: [.NoUnacceptedMessage, .NoQueueOverfill], checkDeadlock: false, maximumStates: 100_000)
        guard case .exhausted(let graph) = report.outcome else {
            Issue.record("The struct pair did not exhaust its graph: \(report)")
            return
        }
        let rendered = try compiledFixture(MeterAndLog.self, in: "PairedMachineCheckingFixtures.swift").render()
        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "struct-meter-and-log",
            checking: ["NoUnacceptedMessage", "NoQueueOverfill"])
        #expect(distinct == graph.transitions.count, "\(output)")
    }

    @Test("The typed receiver stores payloads in FIFO order in the generated pair and in pinned TLC",
          .enabled(if: pinnedTLCIsInstalled))
    func typedPayloadDelivery() throws {
        typealias Pair = MisleadingMeterAndLog
        let initial = try Pair.Machine.makeMachine()
        var path = initial.interleaving
        try #require(try !path.isEnabled(.deliver_meter_reading))
        try path.send(.meter_tick)
        for (pending, previous, last) in [(2, 0, 0), (1, 0, 11), (0, 11, 12)] {
            let projection = try path.formalProjection(of: path.snapshot)
            let fields = Dictionary(uniqueKeysWithValues: projection.entries.map { ($0.token.description, $0.value) })
            guard case .tuple(let queue)? = fields["meterOutbox"] else {
                Issue.record("The generated interleaving did not expose its meter queue")
                return
            }
            #expect(queue.count == pending)
            #expect(fields["logOutbox"] == .tuple([]))
            #expect(fields["logPrevious"] == .int(previous))
            #expect(fields["logLast"] == .int(last))
            try #require(try path.isEnabled(.deliver_meter_reading) == (pending > 0))
            if pending > 0 { try path.send(.deliver_meter_reading) }
        }
        var live = initial
        try live.send(.meter(.tick))
        #expect(live.interleaving.snapshot == path.snapshot)

        let file = testSourceFile("PairedMachineCheckingFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        // MeterAndLog uses the same spelling. Change only the wire next to this fixture's goal.
        let route = "as: Log.Action.Delivery.record)\n        Reachable(\"storedReadings\")"
        try #require(source.components(separatedBy: route).count == 2)
        let wrong = source.replacingOccurrences(of: route,
            with: "as: Log.Action.Delivery.discard)\n        Reachable(\"storedReadings\")")
        let result = try runExternalGeneratedConsumer(files: [(file.lastPathComponent, wrong), ("CheckWrongWire.swift", """
            @main struct CheckWrongWire {
                static func main() throws {
                    var pair = try MisleadingMeterAndLog.Machine.makeMachine()
                    try pair.send(.meter(.tick))
                    precondition(pair.state.log.previous == -11 && pair.state.log.last == -12)
                    let waiting = try pair.interleaving.isEnabled(.deliver_meter_reading)
                    precondition(!waiting)
                }
            }
            """)])
        try #require(result.status == 0, "\(result.output)")

        for (authored, hasWrongReceiver) in [(source, false), (wrong, true)] {
            let rendered = try CompiledModel(source: authored, declarationNamed: String(describing: Pair.self),
                fileName: file.path).render()
            let bundle = try rendered.tlaBundle(checking: ["NoQueueOverfill", "NoUnacceptedMessage"], checkDeadlock: false)
            try #require(!bundle.usesConfiguredInt64)
            let outcome = try probeTypedPayloadDelivery(bundle, id: hasWrongReceiver ? "payload-wire-wrong" : "payload-wire")
            if hasWrongReceiver {
                try #require(outcome.outcome == .safetyViolation, "\(outcome.output)")
                try #require(outcome.output.contains("Invariant ExpectedPayloadDelivery is violated"), "\(outcome.output)")
                let failed = try terminalState(in: outcome.output)
                #expect(failed.contains("deliver_meter_reading"))
                #expect(failed.contains("logPrevious = 0"))
                #expect(failed.contains("logLast = -11"))
            } else {
                try #require(outcome.outcome == .completed, "\(outcome.output)")
            }
        }
    }

    private func probeTypedPayloadDelivery(_ bundle: TLAModuleBundle, id: String) throws
        -> (outcome: TLCExecutionOutcome, output: String) {
        let dependencies: [TLAModuleBundle.ModuleDependency]? = if case let .compiled(_, _, edges) = bundle.provenance {
            edges
        } else {
            nil
        }
        let declaredEdges = try #require(dependencies, "Expected the compiler's declared import edges")
        let probe = "PayloadWireProbe"
        // The probe keeps the generated actions and only excludes direct external calls to the log.
        let source = #"""
            ---- MODULE \#(probe) ----
            EXTENDS \#(bundle.root.name), Sequences, TLC
            ProbeNext == meter_tick \/ deliver_meter_reading
            ExpectedPayloadDelivery ==
                /\ logOutbox = <<>>
                /\ IF ~meterTicked
                   THEN (meterOutbox = <<>> /\ logPrevious = 0 /\ logLast = 0 /\ ~(ENABLED deliver_meter_reading))
                   ELSE CASE Len(meterOutbox) = 2 ->
                                  (meterOutbox[1][2][1][2] = 11 /\ meterOutbox[2][2][1][2] = 12
                                   /\ logPrevious = 0 /\ logLast = 0 /\ (ENABLED deliver_meter_reading))
                          [] Len(meterOutbox) = 1 ->
                                  (meterOutbox[1][2][1][2] = 12 /\ logPrevious = 0 /\ logLast = 11
                                   /\ (ENABLED deliver_meter_reading))
                          [] meterOutbox = <<>> ->
                                  (logPrevious = 11 /\ logLast = 12 /\ ~(ENABLED deliver_meter_reading))
                          [] OTHER -> FALSE
            ExpectedStates == TLCGet("stats").distinct = 4
            ====
            """#
        let configuration = """
            INIT Init
            NEXT ProbeNext
            CHECK_DEADLOCK FALSE
            INVARIANT NoQueueOverfill NoUnacceptedMessage ExpectedPayloadDelivery
            POSTCONDITION ExpectedStates
            """
        return try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, source)],
            root: probe, cfg: configuration, id: id, dependencies: declaredEdges + [
                .init(importingModule: probe, importedModule: bundle.root.name, structuralPath: []),
            ])
    }

    @Test("A quiet accessory requires power exactly when it is connected")
    func resetPolicy() {
        #expect(ResetPolicy.accepts(false, false))
        #expect(ResetPolicy.accepts(false, true))
        #expect(!ResetPolicy.accepts(true, false))
        #expect(ResetPolicy.accepts(true, true))
    }

    // The pinned comparison runs this same client and checks its state count against TLC.
    @Test("The standalone accessory app finds the missed reset and checks the repair",
          .enabled(if: !pinnedTLCIsInstalled))
    func accessoryResetClient() throws {
        _ = try checkAccessoryResetClient()
    }

    private func checkAccessoryResetClient() throws -> (RenderedSpecification, Int) {
        let fixture = packageRoot().appendingPathComponent(
            "Examples/ApplePlatformExamples/Sources/AccessoryReset/AccessoryResetPair.swift")
        let source = try String(contentsOf: fixture, encoding: .utf8)
        let rendered = try CompiledModel(source: source, declarationNamed: "AccessoryResetPair",
            fileName: fixture.path, linked: TLAStandardLibrary.linked + [ResetPolicy.self]).render()
        let bundle = rendered.tlaBundle
        try bundle.validateDeclaredClosure()
        #expect(bundle.imports.filter { $0.name == "ResetPolicy" }.count == 1)
        #expect(bundle.tla.contains("ResetPolicy!accepts("))

        let native = try runExternalGeneratedConsumer(files: [
            (fixture.lastPathComponent, source),
            ("CheckAccessoryReset.swift", Self.nativeAccessoryResetCheck),
        ], linkedLibrary: ("AccessoryPolicy", "AccessoryModelPlugin"))
        try #require(native.status == 0, "\(native.output)")
        let nativeCount = try #require(Int(native.output.trimmingCharacters(in: .whitespacesAndNewlines)), "\(native.output)")
        return (rendered, nativeCount)
    }

    @Test("The app pair reaches the reset defect and holds the rule after installing notices",
          .enabled(if: pinnedTLCIsInstalled))
    func accessoryResetRepair() throws {
        let (rendered, nativeCount) = try checkAccessoryResetClient()
        let broken = try rendered.tlaBundle(checking: ["AccessoryNeedsPower"], checkDeadlock: false)
        let failure = try pinnedTLCRun(bundle: broken, id: "accessory-reset-without-notice")
        try #require(failure.outcome == .safetyViolation, "\(failure.output)")
        #expect(failure.output.contains("Invariant AccessoryNeedsPower is violated"), "\(failure.output)")
        let wrong = try terminalState(in: failure.output)
        #expect(wrong.contains("hubPowered = FALSE"))
        #expect(wrong.contains("hubSendsResetNotice = FALSE"))
        #expect(wrong.contains("accessoryConnected = TRUE"))
        #expect(wrong.contains("hubOutbox = <<>>") && wrong.contains("accessoryOutbox = <<>>"))

        // The reachability goal gets its own run so it cannot stop the exhaustive safety check.
        // TLC represents reaching the goal as a violation of the goal's negation.
        try #require(rendered.reachabilityNames.contains("ResetNoticeInstalled"))
        let installation = try rendered.tlaBundle(checking: ["ResetNoticeInstalled"], checkDeadlock: false)
        let reached = try pinnedTLCRun(bundle: installation, id: "accessory-reset-notice-installed")
        try #require(reached.outcome == .safetyViolation, "\(reached.output)")
        #expect(reached.output.contains("Invariant ResetNoticeInstalled is violated"), "\(reached.output)")
        let installed = try terminalState(in: reached.output)
        #expect(installed.contains("hub_installResetNotice"))
        #expect(installed.contains("hubSendsResetNotice = TRUE"))

        let (distinct, output) = try pinnedTLCDistinctStates(rendered, id: "accessory-reset-after-install",
            checking: ["InstalledNoticeKeepsAccessorySafe"])
        #expect(distinct == nativeCount, "\(output)")
    }

    private func terminalState(in output: String) throws -> Substring {
        let start = try #require(output.range(of: "\nState ", options: .backwards), "\(output)")
        return output[start.upperBound...]
    }

    private static let nativeAccessoryResetCheck = #"""
        import SwiftTLA

        @main struct CheckAccessoryReset {
            static func main() throws {
                let initial = try AccessoryResetPair.Machine.makeMachine()
                let broken = try initial.checkReport(properties: [.AccessoryNeedsPower],
                    checkDeadlock: false, maximumStates: 256)
                guard case .counterexample(let witness) = broken.outcome,
                      witness.violations == [.invariant(.AccessoryNeedsPower)],
                      let last = witness.transitions.last else { fatalError(broken.description) }
                precondition(last.action == .hub_reset, broken.description)
                precondition(!last.after.state.hubPowered && !last.after.state.hubSendsResetNotice
                    && last.after.state.accessoryConnected, broken.description)

                let repaired = try initial.checkReport(properties: [.InstalledNoticeKeepsAccessorySafe, .ResetNoticeInstalled],
                    checkDeadlock: false, maximumStates: 256)
                guard case .exhausted(let graph) = repaired.outcome,
                      repaired.propertyResults[.InstalledNoticeKeepsAccessorySafe]?.observed == .satisfied,
                      case .reached(let path, _)? = repaired.goals[.ResetNoticeInstalled]
                else { fatalError(repaired.description) }
                precondition(path.compactMap(\.action) == [.hub_installResetNotice], repaired.description)
                var installed = initial
                try installed.send(.hub(.installResetNotice))
                var delivery = initial.interleaving
                try delivery.send(.hub_installResetNotice)
                precondition(path.last?.state == delivery.snapshot, repaired.description)
                // The public send also drains the installation notice. The initial accessory is idle.
                try delivery.send(.discard_hub_linkLost)
                precondition(delivery.snapshot == installed.interleaving.snapshot, repaired.description)
                print(graph.transitions.count)
            }
        }
        """#
}
