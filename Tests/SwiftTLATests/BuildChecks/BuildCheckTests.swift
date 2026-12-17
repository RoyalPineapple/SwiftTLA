#if os(macOS) || os(Linux)
import Foundation
import SwiftTLA
import Testing
@testable import SwiftTLABuildChecks

struct BuildCheckTests {
    private typealias Scenario = BuildCheckCounter.Machine.ValidationScenario
    private let origin = BuildCheckOrigin(runID: "fresh-test", toolVersions: ["swift": "test-toolchain"],
        startedAt: Date(timeIntervalSinceReferenceDate: 1))

    @Test("Exact evidence authorizes successful reuse and remains bound to its request")
    func exactCompletion() throws {
        let scenario = Scenario.run("safe", configuration: .init(violate: false), checking: [.bounded], deadlock: nil)
        let request = try request(for: scenario)
        let run = try BuildCheck.run(request: request, scenario: scenario, origin: origin)
        #expect(run.receipt.properties["bounded"]?.observed == .satisfied)
        #expect(run.receipt.properties["bounded"]?.expected == .satisfied)
        #expect(run.receipt.scope.stop == .exhausted)
        #expect(run.receipt.scope.comparison == .exact)
        #expect(run.receipt.scope.traversal?.distinctStates == 3)
        #expect(run.decision(policy: .strict).severity == .success)
        #expect(run.receipt.matchesCache(request: request, toolVersions: origin.toolVersions))

        let changed = Scenario.run("safe", configuration: .init(violate: true), checking: [.bounded], deadlock: nil)
        #expect(throws: BuildCheckError.requestMismatch) {
            try BuildCheck.run(request: request, scenario: changed, origin: origin)
        }
        let receipt = try JSONDecoder().decode(BuildCheckReceipt.self, from: JSONEncoder().encode(run.receipt))
        #expect(receipt == run.receipt)
        #expect(receipt.matchesCache(request: request, toolVersions: origin.toolVersions))
        #expect(!receipt.matchesCache(request: request, toolVersions: ["swift": "stale"]))
    }

    @Test("An observed violation retains its expectation, authored diagnostic and actual public trace")
    func counterexamplePresentation() throws {
        let broken = Scenario.run("broken", configuration: .init(violate: true), checking: [.bounded], deadlock: nil)
        let run = try BuildCheck.run(request: request(for: broken), scenario: broken, origin: origin)
        let detail = try #require(run.receipt.counterexample)
        #expect(detail.steps.compactMap(\.action) == ["tick", "tick"])
        #expect(detail.publicSendReplay)
        #expect(run.receipt.properties["bounded"]?.observed == .violated)
        #expect(run.receipt.properties["bounded"]?.expected == .satisfied)
        #expect(run.decision(policy: .warn).severity == .error)
        let diagnostic = try #require(run.decision(policy: .strict).diagnostics.first)
        #expect(diagnostic.location?.fileID.hasSuffix("BuildCheckFixtures.swift") == true)
        #expect(diagnostic.xcodeDescription.contains(": error:"))
        #expect(diagnostic.message.contains("tick → tick"))
        #expect(!run.receipt.matchesCache(request: run.receipt.request, toolVersions: origin.toolVersions))

        let expected = Scenario.run("expected", configuration: .init(violate: true), checking: [],
            expectingViolations: [.bounded], deadlock: nil)
        let anticipated = try BuildCheck.run(request: request(for: expected), scenario: expected, origin: origin)
        #expect(anticipated.receipt.properties["bounded"]?.observed == .violated)
        #expect(anticipated.receipt.properties["bounded"]?.expected == .violated)
        #expect(anticipated.receipt.scope.stop == .counterexample)
        #expect(anticipated.decision(policy: .warn).severity == .warning)
        #expect(anticipated.decision(policy: .strict).severity == .error)
        #expect(!anticipated.receipt.matchesCache(request: anticipated.receipt.request, toolVersions: origin.toolVersions))
    }

    @Test("State limits and projected exploration cannot issue proof of exact completion")
    func limitedEvidence() throws {
        let full = Scenario.run("capped", configuration: .init(violate: false), checking: [.bounded], deadlock: nil)
        let capped = try BuildCheck.run(request: request(for: full, limit: 1), scenario: full, origin: origin)
        #expect(capped.receipt.scope.stop == .stateLimit)
        #expect(capped.receipt.exactIssues.contains("the search reached its state limit"))
        #expect(capped.decision(policy: .warn).severity == .warning)
        #expect(capped.decision(policy: .strict).severity == .error)
        #expect(!capped.receipt.matchesCache(request: capped.receipt.request, toolVersions: origin.toolVersions))

        let projected = Scenario.run("viewed", configuration: .init(violate: true), checking: [.bounded],
            deadlock: nil, view: .collapse)
        let viewed = try BuildCheck.run(request: request(for: projected), scenario: projected, origin: origin)
        #expect(viewed.receipt.scope.identity == .view)
        #expect(viewed.receipt.exactIssues.contains("the search used a VIEW"))
        #expect(viewed.decision(policy: .warn).severity == .warning)
        #expect(viewed.decision(policy: .strict).severity == .error)
        #expect(!viewed.receipt.matchesCache(request: viewed.receipt.request, toolVersions: origin.toolVersions))
    }

    @Test("A full message queue keeps a held property from passing a strict build or being reused")
    func fullQueueIsIncomplete() throws {
        let scenario = CapacityOne.Machine.ValidationScenario.run("one waiting", checking: [.NoThreeWaiting], deadlock: nil)
        let request = try BuildCheckRequest(name: "queue", scenario: scenario, maximumStates: 100, timeoutSeconds: 30)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = BuildCheckCache(directory: directory)
        let inputs = BuildCheckInputManifest(target: "queue-test", compilerFlags: [], files: ["test": #filePath])
        for _ in 1...2 {
            let checked = try cache.run(request: request, scenario: scenario, origin: origin, inputs: inputs)
            #expect(checked.source == .fresh)
            // The property is false with room for three messages. It holds here only because the queue refused a push.
            #expect(checked.receipt.scope.stop == .exhausted)
            #expect(checked.receipt.properties.values.map(\.observed) == [.satisfied])
            let rejected = try #require(checked.receipt.scope.traversal?.queueCapacityRejections)
            #expect(rejected > 0)
            #expect(checked.receipt.exactIssues == ["a full message queue rejected steps"])
            #expect(checked.decision(policy: .warn).severity == .warning)
            let strict = checked.decision(policy: .strict)
            #expect(strict.severity == .error)
            #expect(strict.diagnostics.first?.message.contains("a full message queue rejected steps") == true)
            #expect(!checked.receipt.matchesCache(request: request, toolVersions: origin.toolVersions))
        }
        #expect(!FileManager.default.fileExists(atPath: directory.path))
    }

    @Test("A wrong expectation is reported with the limits of the search that produced the result")
    func mismatchStatesSearchLimits() throws {
        func diagnostic(_ result: BuildCheckResult) throws -> String {
            let decision = result.decision(policy: .warn)
            #expect(decision.severity == .error)
            #expect(decision.diagnostics.count == 1)
            return try #require(decision.diagnostics.first).message
        }
        let queue = CapacityOne.Machine.ValidationScenario.run("one waiting", checking: [],
            expectingViolations: [.NoThreeWaiting], deadlock: nil)
        let queueRequest = try BuildCheckRequest(name: "queue", scenario: queue, maximumStates: 100, timeoutSeconds: 30)
        let full = try diagnostic(BuildCheck.run(request: queueRequest, scenario: queue, origin: origin))
        #expect(full.contains("was satisfied, expected violated. Search limits: a full message queue rejected steps."))

        let projected = Scenario.run("viewed", configuration: .init(violate: true), checking: [],
            expectingViolations: [.bounded], deadlock: nil, view: .collapse)
        let viewed = try diagnostic(BuildCheck.run(request: request(for: projected), scenario: projected, origin: origin))
        #expect(viewed.contains("bounded was satisfied, expected violated. Search limits: the search used a VIEW"))

        // The control: an exact, complete search has no limits to state.
        let safe = Scenario.run("safe", configuration: .init(violate: false), checking: [],
            expectingViolations: [.bounded], deadlock: nil)
        let complete = try diagnostic(BuildCheck.run(request: request(for: safe), scenario: safe, origin: origin))
        #expect(complete == "counter-check: bounded was satisfied, expected violated.")
    }

    @Test("The request rejects missing selections and invalid resource limits")
    func invalidRequest() throws {
        let empty = Scenario.run("nothing", configuration: .init(violate: false), checking: [], deadlock: nil)
        #expect(throws: BuildCheckError.noRequirements) { try request(for: empty) }

        let full = Scenario.run("full", configuration: .init(violate: false), checking: [.bounded], deadlock: nil)
        #expect(throws: BuildCheckError.invalidBudget) { try request(for: full, limit: 0) }
        #expect(throws: BuildCheckError.invalidBudget) {
            try BuildCheckRequest(name: "check", scenario: full, maximumStates: 8, timeoutSeconds: .infinity)
        }
    }

    private func request(for scenario: Scenario, limit: Int = 8) throws -> BuildCheckRequest {
        try .init(name: "counter-check", scenario: scenario, maximumStates: limit, timeoutSeconds: 30)
    }
}
#endif
