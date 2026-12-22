import Testing
@testable import SwiftTLA

struct EnabledActionPayloadTests {
    @Test func enablednessUsesTheGeneratedPayloadLabelForAnUnlabeledMethod() throws {
        var machine = try EnabledActionPayload.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.move(step: 1)])
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)

        try machine.send(.move(step: 1))
        #expect(machine.state.value == 1)
        #expect(try machine.enabledActions().isEmpty)
        #expect(try machine.violatedInvariants(atLevel: 2).isEmpty)
    }
}
