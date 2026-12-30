@testable import SwiftTLA
import Testing

/// A holder of owned members tells its states apart by its members' states too, however deep: a step that changes
/// only a nested member's field is a new state.
struct NestedOwnedKeyTests {
    @Test("a change only inside a nested owned member is a new state")
    func nestedMemberTellsStatesApart() throws {
        let room = LampRoom()
        let flipped = { var room = room; _ = room._apply(.flip); return room }()
        #expect(room._sameTurnState(as: LampRoom()))
        #expect(!room._sameTurnState(as: flipped))
        #expect(room.structuralIdentity != flipped.structuralIdentity)
        let graph = try ReachabilityGraph(initialMachines: _CheckedSubject<LampRoom>.initialMachines(), maximumStates: 2)
        #expect(graph.stateCount == 2)
        #expect(graph.edgeCount == 2)
        for state in graph.states {
            let targets = try #require(graph.transitions[state])
            #expect(targets.map(\.action) == [.flip])
            #expect(targets.first?.target != state)
        }
    }
}
