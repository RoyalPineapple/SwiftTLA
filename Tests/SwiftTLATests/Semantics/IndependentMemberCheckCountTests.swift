@testable import SwiftTLA
import Testing

/// Member calls written one after another run as written, and a refusal in any of them leaves the whole model as it
/// was (Tests/GateTests/IndependentMemberCheckTests.swift shows the gate's side). The counts are worked out by hand.
struct IndependentMemberCheckCountTests {
    @Test("A press flips the lamp and counts, or does neither: three states")
    func lampAndCounter() throws {
        let report = try CheckRequest<LampAndCounter.Machine>("lamp and counter",
            checking: Set(LampAndCounter.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
    }

    @Test("A refused press changes nothing: the lamp flipped before the counter said no, and the flip is undone")
    func refusedPressRunsNoBody() throws {
        var machine = try LampAndCounter.Machine.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        #expect(throws: (any Error).self) { _ = try machine.send(.press) }
        #expect(try machine._liveState.lamp.flips == 2)
        #expect(try machine._liveState.counter.count == 2)
    }

    @Test("A check that reads what an earlier call wrote sees the new value: three states")
    func aLaterCheckSeesTheEarlierWrite() throws {
        let report = try CheckRequest<CountThenLight.Machine>("count then light", checking: [], deadlock: nil)
            .checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
        var machine = try CountThenLight.Machine.makeMachine()
        _ = try machine.send(.press)
        #expect(try machine._liveState.lamp.lit)
        _ = try machine.send(.press)
        #expect(throws: (any Error).self) { _ = try machine.send(.press) }
        #expect(try machine._liveState.counter.count == 2)
    }

    @Test("A press that counts itself and then asks a counter that says no changes nothing: three states")
    func ownWriteBeforeARefusingMember() throws {
        let report = try CheckRequest<CountedPress.Machine>("counted press",
            checking: Set(CountedPress.Machine.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
        var machine = try CountedPress.Machine.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        #expect(throws: (any Error).self) { _ = try machine.send(.press) }
        #expect(try machine._liveState.presses == 2)
        #expect(try machine._liveState.counter.count == 2)
    }
}
