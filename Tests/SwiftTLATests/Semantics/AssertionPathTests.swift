import Foundation
@testable import SwiftTLA
@testable import SwiftTLACompiler
import Testing
import UpstreamParity

private let fixtures = "AssertionPathFixtures.swift"

/// The machine takes the TLA+ export's labelled edges when a turn asserts or a case ends with `break`.
struct AssertionPathTests {
    @Test("A false assertion removes only the choice path it is on")
    func choicePathKeepsTheOtherChoice() throws {
        let machine = try #require(try ChoicePathAssertion.initialMachines().first)
        #expect(try machine.successors(for: .pick).map(\.value) == [2])
    }

    @Test("A seeded checked step skips the failed assertion and commits only the successful arm")
    func selectedAssertionPath() throws {
        for seed in UInt64(0)..<16 {
            var generator = SeededGenerator(state: seed)
            var choice = try ChoicePathAssertion(configuredWith: .init())
            try choice.step(.pick, using: &generator)
            #expect(choice.value == 2)
        }
    }

    #if os(macOS) || os(Linux)
    // Each check runs in a child: a machine that ran the author's step into a false Swift assert would stop it.
    @Test("A single endless step with no program counter is guarded by its assertion")
    func endlessStepIsGuarded() async {
        await #expect(processExitsWith: .success) {
            let result = try ReachabilityGraph.check(initialMachines: EndlessAssertion.initialMachines(), maximumStates: 8)
            guard case .counterexample(let witness) = result else { preconditionFailure("expected a counterexample") }
            precondition(witness.violations == [.invariant(.__pcal_assert_0)])
            precondition(witness.trace.map(\.action) == [nil, .bump, .bump])
        }
    }

    @Test("A run to completion takes an asserting step in place and stops the program at the false assertion")
    func runToCompletionStopsAtTheAssertion() async throws {
        let exit = try await #require(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try InPlaceAssertion(configuredWith: .init())
            _ = try? machine.runToCompletion(maximumSteps: 4)
        }
        let stderr = String(decoding: exit.standardErrorContent, as: UTF8.self)
        #expect(stderr.split(separator: "\n").contains {
            $0.contains("AssertionPathFixtures.swift:") && $0.contains("assert failed")
        }, "\(stderr)")
    }

    @Test("A run to completion takes an asserting step whose assertion holds in place, to its end")
    func runToCompletionPassesATrueAssertion() async throws {
        var machine = try TrueAssertion(configuredWith: .init())
        _ = try machine.runToCompletion(maximumSteps: 4)
        #expect(machine.log == [1])
    }
    #endif

    @Test("The ordinary export reports the failing third bump before the refused transition",
          .enabled(if: pinnedTLCIsInstalled))
    func ordinaryActionSafetyChecksAssertions() throws {
        let request = CheckRequest<EndlessAssertion>("endless", checking: [], deadlock: nil)
        let ordinary = try checkedScenario(request, in: fixtures, captureFailures: false)
        let bundle = try ordinary.tlaBundle(checking: [], checkDeadlock: false)
        try #require(bundle.cfg.contains("INVARIANT bump_defined\n"), "\(bundle.cfg)")
        let (outcome, log) = try pinnedTLCRun(bundle: bundle, id: "ordinary-assertion-before-bump")
        try #require(outcome == .safetyViolation, "\(log)")
        #expect(log.contains("Invariant bump_defined is violated"), "\(log)")
        #expect(log.contains("value = 2"), "\(log)")
    }

    @Test("A step that asserts runs in place")
    func assertingStepRunsInPlace() throws {
        let report = try compiledFixture(InPlaceAssertion.self, in: fixtures).executionReport
        #expect(report.actions.first { $0.name == "write" }?.run == .authoredInPlace)
    }

    /// `CheckedOutputTLCTests.assertionPathsHaveTheMachinesEdges` holds TLC's graph of the export to these edges.
    @Test("The machine takes TLC's labelled edges past a false assertion")
    func edgesPastAFalseAssertion() throws {
        var endless = try #require(try EndlessAssertion.initialMachines().first)
        #expect(try endless.successors(for: .bump).map(\.value) == [1])
        try endless.step(.bump)
        #expect(try endless.successors(for: .bump).map(\.value) == [2])
        try endless.step(.bump)
        #expect(try endless.successors(for: .bump).isEmpty)
        let written = try #require(try InPlaceAssertion.initialMachines().first)
        #expect(try written.successors(for: .write).isEmpty)
    }

    @Test("TLC takes the machine's labelled edges where `break` ends a case", .enabled(if: pinnedTLCIsInstalled))
    func tailBreakMatchesTLC() throws {
        try expectSameEdges(TailBreak.self, "TailBreak", id: "tail-break", states: 8)
    }

    private func expectSameEdges<Machine: GeneratedModelMachine>(
        _: Machine.Type, _ name: String, id: String, states: Int
    ) throws where Machine.Configuration == EmptyModelConfiguration {
        let scenario = CheckRequest<Machine>(name, checking: [], deadlock: nil)
        let rendered = try checkedScenario(scenario, in: fixtures)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (report, _) = try expectCompleteConfiguredTLCMatch(scenario: scenario, caseID: id,
            rendered: rendered, maximumStates: states, in: directory)
        print("Semantic probe · \(id) · states=\(report.states) edges=\(report.edges)")
    }
}
