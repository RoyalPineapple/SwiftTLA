@testable import CheckFixtures
import SwiftTLA
import SwiftTLATesting
import Testing

/// The caller sees the bell's synchronous output through the holder's authored handler.
/// Each accepted press must increment both counts exactly once.
struct PublicRouteTests {
    private func dispatch<M: Model>(_ model: inout M, _ input: M.Input) throws(Refusal) -> M.Reply {
        try model.step(input)
    }

    @Test("Named calls, typed dispatch, live inputs and both graph requests agree through refusal")
    func ownedHandlerRoute() async throws {
        typealias Machine = _CheckedSubject<HandledDoorbell>
        var named = HandledDoorbell()
        var generic = HandledDoorbell()
        let root = try Machine(configuredWith: .init())
        var value = root
        let actor = try await Machine.Actor(machine: root, handler: nil)
        var replay = root

        let result = try root.check(properties: [.heardNoMoreThanRung], checkDeadlock: false, maximumStates: 3)
        guard case .exhausted(let graph) = result else {
            Issue.record("The owned handler must preserve the invariant")
            return
        }
        let edges = graph.transitions
        #expect(graph.initialStates == [root.snapshot])
        #expect(edges.count == 3)
        #expect(edges.values.map(\.count).sorted() == [0, 1, 1])
        for count in 1...2 {
            let row = try #require(edges[replay.snapshot])
            try #require(row.count == 1)
            #expect(row[0].action == .press)
            try replay.step(row[0].action)
            #expect(replay.snapshot == row[0].target)

            try named.press()
            guard case .press = try dispatch(&generic, .press) else {
                Issue.record("The press must return its authored reply")
                return
            }
            _ = try value.send(.press)
            try await actor.send(.press)
            let live = try await actor.model
            #expect(named.heard == count && named.bell.rings == count)
            #expect(generic.structuralIdentity == named.structuralIdentity)
            #expect(live.structuralIdentity == named.structuralIdentity)
            #expect(value.snapshot == replay.snapshot)
        }

        let final = replay.snapshot
        #expect(edges[final]?.isEmpty == true)
        #expect(try !value.isEnabled(.press))
        #expect(throws: Refusal.self) { try named.press() }
        #expect(throws: Refusal.self) { try dispatch(&generic, .press) }
        // A single replay step selects from the checked row. Live sends carry the authored guard.
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "No step of this action can be taken in this state")) {
            try replay.step(.press)
        }
        let refused = GeneratedMachineError.noMatchingSuccessor(reason: "rings < 2 does not hold")
        #expect(throws: refused) { try value.send(.press) }
        await #expect(throws: refused) { try await actor.send(.press) }
        #expect(named.heard == 2 && named.bell.rings == 2)
        #expect(generic.structuralIdentity == named.structuralIdentity)
        #expect(value.snapshot == final && replay.snapshot == final)
        let parked = try await actor.model
        #expect(parked.structuralIdentity == named.structuralIdentity)

        let trace = try graph.trace(to: final)
        let report = try await #check(HandledDoorbell.self, claims: \.heardTwice, maximumStates: 3)
        let witness = try #require(report.witnesses["heardTwice"])
        #expect(report.distinctStates == 3)
        #expect(trace.compactMap(\.action) == [.press, .press])
        #expect(witness.steps.map { $0.state["self.heard"] } == ["0", "1", "2"])
        #expect(witness.steps.map { $0.turn?.events.moves.map(\.action) } ==
                [[], ["press", "bellSaid"], ["press", "bellSaid"]])
        #expect(witness.steps.flatMap { $0.turn?.events.moves.compactMap { $0.output?.effect } ?? [] } == ["ring", "ring"])
    }
}
