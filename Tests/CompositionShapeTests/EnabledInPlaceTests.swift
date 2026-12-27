@testable import SwiftTLA
import Testing

@Suite("A step that asks isEnabled before it writes runs in place, and asking after a write does not build")
struct EnabledInPlaceTests {
    @Test("An enabled input blocks the turn, and a disabled input lets it run exactly once")
    func processAsksTheStruct() throws {
        typealias Machine = WaitsForOpening.Machine
        var model = WaitsForOpening()
        let turn = try #require(Machine._heldTurns.first)
        #expect(try Machine._heldMachine(model).isEnabled(.open))
        #expect(try !Machine._heldTake(turn, on: &model))
        #expect(!model.ready && model.count == 0)
        #expect(Machine._heldApply(.open, on: &model))
        #expect(try !Machine._heldMachine(model).isEnabled(.open))
        #expect(!Machine._heldApply(.open, on: &model))
        #expect(try Machine._heldTake(turn, on: &model))
        #expect(model.ready && model.count == 1)
        #expect(try Machine._heldTake(turn, on: &model))
        #expect(try !Machine._heldTake(turn, on: &model))
        #expect(model.count == 2)
    }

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

    @Test("An own-only input queries admission on the holder and preserves the member")
    func holderQueriesItsOwnInput() throws {
        var holder = OpeningHolder()
        try holder.child.open()
        #expect(!holder._apply(.cancel))
        #expect(!holder.cancelled && holder.child.opened)
        #expect(holder._apply(.begin))
        #expect(holder._apply(.cancel))
        #expect(holder.started && holder.cancelled && holder.child.opened)
        #expect(!holder._apply(.cancel))
    }
}
