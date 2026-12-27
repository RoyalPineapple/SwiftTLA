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
        #expect(room._linkedKey != flipped._linkedKey)
        let composition = try #require(LinkedComposition(composing: room, inputs: [.flip]))
        let explored = try composition.explore()
        #expect(explored.states.count == 2)
        #expect(explored.edges.count == 2)
    }
}
