@testable import SwiftTLA
import Testing

@Suite("A step that asks isEnabled before it writes runs in place, and asking after a write does not build")
struct EnabledInPlaceTests {
    /// The input runs on the struct: refused while `open` could still run, taken once it cannot.
    @Test func inputAsksTheStruct() {
        var model = AsksAboutOpening()
        #expect(!AsksAboutOpening.Machine._heldApply(.step, on: &model))
        #expect(model.count == 0)
        #expect(AsksAboutOpening.Machine._heldApply(.open, on: &model))
        #expect(AsksAboutOpening.Machine._heldApply(.step, on: &model))
        #expect(model.count == 1)
    }

    /// The machine path gives the same answers.
    @Test func machineAgrees() throws {
        var machine = try AsksAboutOpening.Machine.makeMachine()
        #expect(throws: (any Error).self) { try machine.send(.step) }
        try machine.send(.open)
        try machine.send(.step)
        #expect(machine.state.count == 1)
    }
}
