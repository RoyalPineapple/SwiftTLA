import SwiftTLA
import Testing

/// The gate refuses a `OneOf` whose alternatives are not records or plain enum cases, so only those shapes are here.
struct StructUnionShapeTests {
    @Test("A compound guard reads the payload only on the matching alternative")
    func presenceInGuard() throws {
        var machine = try NestedUnionPresence.Machine.makeMachine()
        let before = machine.snapshot
        #expect(try machine.enabledActions() == [.read])
        try machine.send(.read)
        #expect(try machine.enabledActions() == [.reset])
        try machine.send(.reset)
        #expect(machine.snapshot == before)
    }
}
