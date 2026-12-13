import AccessoryPolicy
import Foundation
import SwiftTLA
import SwiftTLANativeCompiler
import SwiftTLAStandardLibraries
import Testing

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
