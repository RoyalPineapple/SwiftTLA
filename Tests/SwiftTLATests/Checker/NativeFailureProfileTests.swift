import CoreFoundation
import Foundation
import SwiftTLA
import Testing
import UpstreamParity

struct NativeFailureProfileTests {
    @Test func profilePreservesBooleanAndIntegerPrefixTypes() throws {
        let mixed = try #require(GeneratedMixedPrefixOverflowModel.Machine.validationScenarios().first)
        let mixedProfile = try profile(mixed, initialMachines: mixed.initialMachines())
        #expect(mixedProfile.schema == "swifttla.native-validation-profile.v4")
        #expect(mixedProfile.before.count == 2)
        let mixedInteger = try #require(mixedProfile.before.first)
        let flag = try #require(mixedProfile.before.last)
        #expect(CFGetTypeID(mixedInteger) == CFNumberGetTypeID())
        #expect(mixedInteger.intValue == 7)
        #expect(CFGetTypeID(flag) == CFBooleanGetTypeID())
        #expect(flag.boolValue)

        let integer = IntegerPrefixFailureModel.Machine.ValidationScenario.run("integerPrefix", checking: [], deadlock: nil)
        let integerProfile = try profile(integer, initialMachines: integer.initialMachines())
        #expect(integerProfile.schema == "swifttla.native-validation-profile.v3")
        #expect(integerProfile.before.count == 1)
        let value = try #require(integerProfile.before.first)
        #expect(CFGetTypeID(value) == CFNumberGetTypeID())
        #expect(value.intValue == 0)
    }

    @Test("Omitting ordered write history preserves the actual successors and evaluation failures")
    func omitsHistoryWithoutChangingTraversal() throws {
        typealias Model = CandidateChoiceFailureModel

        enum Event: Equatable {
            case state(Int, Int)
            case edge(Int, Model.Action, Int)
            case failure(Int, Model.Action, NativeMachineEvaluationError)
        }

        let machine = try Model.Machine.makeMachine()
        let checking = ModelChecks<Model.Machine.Property>(properties: [], checkDeadlock: false)
        func run(_ checks: ModelChecks<Model.Machine.Property>) throws
            -> (summary: MachineValidationSummary<Model.Machine.Property>, events: [Event]) {
            var events: [Event] = []
            let summary = try MachineValidator.run(initialMachines: [machine], maximumStates: 2,
                checking: checks, stopOnViolation: false) { event in
                    switch event {
                    case .state(let id, let snapshot, _, _, _): events.append(.state(id, snapshot.state.result))
                    case .edge(let source, let action, let target): events.append(.edge(source, action, target))
                    case .evaluationFailure(let source, let action, let reason): events.append(.failure(source, action, reason))
                    default: Issue.record("Unexpected validation event: \(event)")
                    }
                }
            return (summary, events)
        }

        let retained = try run(checking)
        let omitted = try run(checking.omittingOrderedActionFailureHistory)
        #expect(retained.summary.orderedActionFailureHistory?.map(\.source) == [0, 1])
        #expect(omitted.summary.orderedActionFailureHistory == nil)
        #expect(omitted.summary.completion == .evaluationFailure(.noSatisfyingChoice))
        #expect(omitted.summary.states == 2 && omitted.summary.edges == 2)
        #expect(omitted.events == retained.events)
        #expect(omitted.events.contains(.edge(0, .pick, 1)))
        #expect(omitted.events.contains(.failure(0, .pick, .noSatisfyingChoice)))
    }

    private func profile<Scenario: ModelValidationScenario>(
        _ scenario: Scenario, initialMachines: [Scenario.Machine]
    ) throws -> (schema: String, before: [NSNumber]) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        _ = try MachineValidationEvidence.write(scenario: scenario, initialMachines: initialMachines,
            caseID: "failure-prefix", maximumStates: 2, stopOnViolation: false,
            to: directory.appendingPathComponent("native.bin"))
        let data = try Data(contentsOf: directory.appendingPathComponent("native.profile.json"))
        let profile = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let schema = try #require(profile["schema"] as? String)
        let history = try #require(profile["orderedActionFailureHistory"] as? [[String: Any]])
        let bindings = try #require(history.first?["before"] as? [[String: Any]])
        return (schema, try bindings.map { try #require($0["value"] as? NSNumber) })
    }
}
