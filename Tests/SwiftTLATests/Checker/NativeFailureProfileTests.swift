import SwiftTLA
import Testing
import UpstreamParity

struct NativeFailureProfileTests {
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
}
