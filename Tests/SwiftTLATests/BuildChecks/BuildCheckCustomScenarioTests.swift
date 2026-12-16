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
        #expect(first.receipt.decision(policy: .strict).severity == .success)
        #expect(!FileManager.default.fileExists(atPath: cache.entry(key).path))

        let second = try cache.run(request: secondRequest, scenario: broken,
            origin: .init(runID: "broken", toolVersions: tools), inputs: inputs)
        #expect(second.source == .fresh)
        #expect(second.receipt.origin.runID == "broken")
        #expect(second.receipt.properties["bounded"]?.observed == .violated)
        #expect(second.receipt.decision(policy: .strict).severity == .error)
    }

    private struct HandwrittenScenario: ModelValidationScenario {
        typealias Machine = BuildCheckCounter.Machine
        typealias Property = Machine.Property

        let violate: Bool
        let name = "handwritten"
        let displayName = "Handwritten scenario"
        let compilationIdentity = "handwritten-scenario-test"
        let behavior = ModelBehavior.initialAndNext
        let checking = ModelChecks<Property>(properties: [.bounded], checkDeadlock: false)
        let expectations: [Property: ValidationExpectation] = [.bounded: .satisfied]
        let deadlockExpectation: ValidationExpectation? = nil
        let enumeratesAllInitialStates = true
        var formalPropertyNames: [Property: String] { Machine.formalPropertyNames }

        func initialMachines() throws -> [Machine] {
            try Machine.initialMachines(configuration: .init(violate: violate))
        }

        // The handwritten projection carries no configuration binding. Only the live
        // machine's configuration distinguishes the two executions in this control.
        func externalRunParameters() throws -> TLAStateProjection? {
            try TLAStateProjection(validating: [])
        }
    }
}
#endif
