import Testing
@testable import SwiftTLA

struct EnabledActionPayloadTests {
    @Test func identityAndArrivalVisitorsCannotConsumeTheSource() throws {
        let start = try EnabledActionPayload(configuredWith: .init())
        var guests: [[EnabledActionPayload.Action]] = []
        var edges: [EnabledActionPayload.Action] = []
        func visitStart() throws {
            var steps: [EnabledActionPayload.Action] = []
            try start.visitOutcomes(for: nil) { outcome in
                if case .step(let step) = outcome {
                    steps.append(step.action)
                    #expect(step.successor.value == 1)
                }
                return true
            }
            guests.append(steps)
        }
        let result = try CheckerRun.run(initialMachines: [start], maximumStates: 2,
            checking: .init(properties: Set(EnabledActionPayload.invariantProperties), checkDeadlock: false),
            stopOnViolation: true, identity: { machine in
                if machine.value == 0 { try visitStart() }
                return machine.value
            }) { event in
                switch event {
                case .state(_, _, true, _, _):
                    try visitStart()
                case .edge(_, let action, _):
                    // The prior endpoint is still suspended while reviewing the move.
                    try visitStart()
                    edges.append(action)
                default: break
                }
            }
        #expect(guests == Array(repeating: [.move(step: 1)], count: 3))
        #expect(edges == [.move(step: 1)])
        #expect(result.completion == .exhausted && result.states == 2 && result.edges == 1)
        #expect(result.violatedInvariants.isEmpty)
    }

    @Test func enablednessUsesTheGeneratedPayloadLabelForAnUnlabeledMethod() throws {
        var machine = try EnabledActionPayload(configuredWith: .init())
        #expect(try machine.enabledActions() == [.move(step: 1)])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        try machine.send(.move(step: 1))
        #expect(machine.value == 1)
        #expect(try machine.enabledActions().isEmpty)
        #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
    }
}
