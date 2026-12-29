@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import Testing

/// Member calls written one after another run as written. Each step tests every condition before its first write, so a
/// refusal leaves the whole model as it was (Tests/GateTests/IndependentMemberCheckTests.swift shows the gate's side). The counts are worked out by hand.
struct IndependentMemberCheckCountTests {
    @Test("A press flips the lamp and counts, or does neither: three states")
    func lampAndCounter() throws {
        let report = try CheckRequest<LampAndCounter.Interleaving>("lamp and counter",
            checking: Set(LampAndCounter.Interleaving.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
    }

    @Test("A refused press changes nothing: it asks the counter before the lamp flips")
    func refusedPressRunsNoBody() throws {
        var machine = try LampAndCounter.Interleaving.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        let before = machine.snapshot
        #expect { try machine.send(.press) } throws: { isRefusal($0) }
        #expect(machine.snapshot == before)
        #expect(try machine._liveState.lamp.flips == 2)
        #expect(try machine._liveState.counter.count == 2)
    }

    @Test("A press that counts itself and then calls the counter tests the counter first: three states")
    func ownWriteBeforeARefusingMember() throws {
        let report = try CheckRequest<CountedPress.Interleaving>("counted press",
            checking: Set(CountedPress.Interleaving.Property.allCases), deadlock: nil).checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return }
        #expect(graph.states.count == 3, "\(report)")
        var machine = try CountedPress.Interleaving.makeMachine()
        _ = try machine.send(.press)
        _ = try machine.send(.press)
        let before = machine.snapshot
        #expect { try machine.send(.press) } throws: { isRefusal($0) }
        #expect(machine.snapshot == before)
        #expect(try machine._liveState.presses == 2)
        #expect(try machine._liveState.counter.count == 2)
    }
}
