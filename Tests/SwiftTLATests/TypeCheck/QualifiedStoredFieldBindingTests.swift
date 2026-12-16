import SwiftTLA
import Testing

struct QualifiedStoredFieldBindingTests {
    @Test func explicitSelfReadsTheLatestWriteAndBareNameReadsTheLocal() throws {
        var swift = QualifiedStoredFieldBindingModel()
        swift.update()
        #expect(swift.value == 3)
        #expect(swift.total == 13)

        var machine = try QualifiedStoredFieldBindingModel.Machine.makeMachine()
        try machine.send(.update)
        #expect(machine.state.value == swift.value)
        #expect(machine.state.total == swift.total)
    }
}
