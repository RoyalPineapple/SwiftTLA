@testable import SwiftTLA
import SwiftTLAMacros
import Testing

/// `step` asks whether `open` could run before it writes anything. Asking after a write is a compile error
/// (`TurnReadingTests.enabledAfterAWriteRefused`).
@TLAModel
struct AsksAboutOpening {
    private(set) var opened = false
    private(set) var count = 0

    @Action mutating func open() throws {
        try #when(!opened)
        opened = true
    }

    @Action mutating func step() throws {
        try #when(!isEnabled(.action(.open)) && count < 3)
        count += 1
    }
}

@Suite("A step that asks isEnabled before it writes runs in place, with the answer for the state it started in")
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
