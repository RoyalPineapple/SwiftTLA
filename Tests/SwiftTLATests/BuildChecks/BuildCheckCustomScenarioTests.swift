#if os(macOS) || os(Linux)
import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLABuildChecks

struct BuildCheckCustomScenarioTests {
    @Test("Handwritten scenarios with equal projected starts still run fresh")
    func customScenarioCannotReuseProjectedStarts() throws {
        let safe = HandwrittenScenario(violate: false)
        let broken = HandwrittenScenario(violate: true)
        let request = try BuildCheckRequest(name: "handwritten", scenario: safe, maximumStates: 8, timeoutSeconds: 30)
        let secondRequest = try BuildCheckRequest(name: "handwritten", scenario: broken, maximumStates: 8, timeoutSeconds: 30)
        #expect(request == secondRequest)

        let safeStarts = try safe.initialMachines()
        let brokenStarts = try broken.initialMachines()
        let population = try BuildCheckPopulation.digest(starts: safeStarts)
        #expect(try BuildCheckPopulation.digest(starts: brokenStarts) == population)
        let safeStart = try #require(safeStarts.first)
        let brokenStart = try #require(brokenStarts.first)
        #expect(!safeStart.hasSameConfiguration(as: brokenStart))

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = BuildCheckCache(directory: directory)
        let inputs = BuildCheckInputManifest(target: "handwritten-scenario-test", compilerFlags: [], files: ["scenario": #filePath])
        let tools = ["checker": "custom-scenario-control"]
        let key = try #require(cache.cacheKey(request: request, toolVersions: tools, startingPopulation: population, inputs: inputs))

        let first = try cache.run(request: request, scenario: safe, origin: .init(runID: "safe", toolVersions: tools), inputs: inputs)
        #expect(first.source == .fresh)
        #expect(first.decision(policy: .strict).severity == .success)
        #expect(!FileManager.default.fileExists(atPath: cache.entry(key).path))

        let second = try cache.run(request: secondRequest, scenario: broken,
            origin: .init(runID: "broken", toolVersions: tools), inputs: inputs)
        #expect(second.source == .fresh)
        #expect(second.receipt.origin.runID == "broken")
        #expect(second.receipt.properties["bounded"]?.observed == .violated)
        #expect(second.decision(policy: .strict).severity == .error)
    }

    @Test("A handwritten scenario whose fairness cannot be evaluated is not a complete check")
    func unavailableFairnessIsIncomplete() throws {
        try expectIncomplete(HandwrittenScenario(violate: false, behavior: .specification, failsFairness: true),
                             maximumStates: 8, issue: "the scenario's fairness could not be evaluated")
    }

    @Test("A handwritten scenario that searches past the requested limit is not a complete check")
    func ignoredStateLimitIsIncomplete() throws {
        try expectIncomplete(HandwrittenScenario(violate: false, ownLimit: 8), maximumStates: 1,
                             issue: "the search visited more states than its limit allows")
    }

    private func expectIncomplete(_ scenario: HandwrittenScenario, maximumStates: Int, issue: String) throws {
        let request = try BuildCheckRequest(name: "handwritten", scenario: scenario, maximumStates: maximumStates, timeoutSeconds: 30)
        let tools = ["checker": "custom-scenario-control"]
        let result = try BuildCheck.run(request: request, scenario: scenario, origin: .init(runID: "incomplete", toolVersions: tools))
        #expect(result.receipt.scope.stop == .exhausted)
        #expect(result.receipt.properties["bounded"]?.observed == .satisfied)
        #expect(result.receipt.exactIssues == [issue])
        #expect(result.decision(policy: .warn).severity == .warning)
        #expect(result.decision(policy: .strict).severity == .error)
        #expect(!result.receipt.matchesCache(request: request, toolVersions: tools))
    }

    private struct HandwrittenScenario: ModelValidationScenario {
        enum Failure: Error { case fairnessUnavailable }

        typealias Machine = BuildCheckCounter.Machine
        typealias Property = Machine.Property

        let violate: Bool
        var behavior = ModelBehavior.initialAndNext
        var failsFairness = false
        /// A limit the scenario uses in place of the requested one.
        var ownLimit: Int?
        let name = "handwritten"
        let displayName = "Handwritten scenario"
        let compilationIdentity = "handwritten-scenario-test"
        let checking = ModelChecks<Property>(properties: [.bounded], checkDeadlock: false)
        let expectations: [Property: ValidationExpectation] = [.bounded: .satisfied]
        let deadlockExpectation: ValidationExpectation? = nil
        let enumeratesAllInitialStates = true
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] {
            try Machine.initialMachines(configuration: .init(violate: violate))
        }

        func fairnessConditions(on machine: Machine) throws -> [MachineFairnessCondition<Machine.Snapshot, Machine.Action>] {
            if failsFairness { throw Failure.fairnessUnavailable }
            return try machine.fairnessConditions()
        }

        func runValidation(
            initialMachines: [Machine], maximumStates: Int, checking: ModelChecks<Property>,
            stopOnViolation: Bool, stopOnReachability: Bool,
            fairness: [MachineFairnessCondition<Machine.Snapshot, Machine.Action>],
            emit: (MachineValidationEvent<Machine>) throws -> Void
        ) throws -> MachineValidationSummary<Property> {
            try MachineValidator.run(initialMachines: initialMachines, maximumStates: ownLimit ?? maximumStates, checking: checking,
                stopOnViolation: stopOnViolation, stopOnReachability: stopOnReachability, fairness: fairness, emit: emit)
        }

        // The handwritten projection carries no configuration binding. Only the live
        // machine's configuration distinguishes the two executions in this control.
        func externalRunParameters() throws -> TLAStateProjection? {
            try TLAStateProjection(validating: [])
        }
    }
}
#endif
