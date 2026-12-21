@testable import SwiftTLA
import Testing

/// Member calls written one after another run their checks first (Tests/GateTests/IndependentMemberCheckTests.swift
/// shows the gate's side). The counts are worked out by hand; TLC finds the same.
struct IndependentMemberCheckCountTests {
    @Test("A press flips the lamp and counts, or does neither: three states")
    func lampAndCounter() throws {
        let report = try CheckRequest<LampAndCounter.Machine>("lamp and counter",
            checking: Set(LampAndCounter.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
        #expect(LampAndCounter._swiftTLAMovedChecks(of: "press").map(\.call) == ["counter.add()"])
    }

    @Test("A refused press changes nothing: the counter says no before the lamp flips")
    func refusedPressRunsNoBody() throws {
        var machine = try LampAndCounter.Machine.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        #expect(throws: (any Error).self) { _ = try machine.send(.press) }
        #expect(try machine._liveState.lamp.flips == 2)
        #expect(try machine._liveState.counter.count == 2)
    }

    @Test("A check that reads what an earlier call writes changes the step when it moves: named at its line")
    func movedCheckThatChangesTheStepFails() throws {
        do {
            _ = try CheckRequest<CountThenLight.Machine>("count then light", checking: [], deadlock: nil)
                .checkReport(maximumStates: 1_000)
            Issue.record("the moved check must be found")
        } catch SystemMachineError.movedChecksChangeTheStep(let message) {
            #expect(message.contains("the checks of `lamp.light(seen: counter.count)` at SwiftTLATests/MovedCheckMismatchFixtures.swift:"),
                    "\(message)")
            #expect(message.contains("run before `counter.add()`"), "\(message)")
        }
    }
}
