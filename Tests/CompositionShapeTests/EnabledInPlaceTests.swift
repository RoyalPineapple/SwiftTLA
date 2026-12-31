@testable import SwiftTLA
import Testing

@Suite("A step that asks isEnabled before it writes runs in place, and asking after a write does not build")
struct EnabledInPlaceTests {
    @Test("An enabled input blocks the turn, and a disabled input lets it run exactly once")
    func processAsksTheStruct() throws {
        typealias Machine = WaitsForOpening
        var model = WaitsForOpening()
        let turn = try #require(Machine._heldTurns.first)
        #expect(try model.isEnabled(.open))
        #expect(try !Machine._heldTake(turn, on: &model, choices: nil, assertions: nil))
        #expect(!model.ready && model.count == 0)
        let opened = model._apply(.open)
        #expect(opened)
        #expect(try !model.isEnabled(.open))
        let repeated = model._apply(.open)
        #expect(!repeated)
        #expect(try Machine._heldTake(turn, on: &model, choices: nil, assertions: nil))
        #expect(model.ready && model.count == 1)
        #expect(try Machine._heldTake(turn, on: &model, choices: nil, assertions: nil))
        #expect(try !Machine._heldTake(turn, on: &model, choices: nil, assertions: nil))
        #expect(model.count == 2)
    }

    /// The input runs on the struct: refused while `open` could still run, taken once it cannot.
    @Test func inputAsksTheStruct() {
        var model = AsksAboutOpening()
        let early = model._apply(.step)
        #expect(!early)
        #expect(model.count == 0)
        let opened = model._apply(.open)
        #expect(opened)
        let advanced = model._apply(.step)
        #expect(advanced)
        #expect(model.count == 1)
    }

    /// The machine path gives the same answers.
    @Test func machineAgrees() throws {
        var machine = try AsksAboutOpening(configuredWith: .init())
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "!isEnabled(.action(.open)) && count < 3 does not hold")) {
            try machine.send(.step)
        }
        try machine.send(.open)
        try machine.send(.step)
        #expect(machine.count == 1)
    }

    @Test("An own-only input makes a choice before its guard and preserves the member")
    func holderChecksChosenGuard() {
        var holder = OpeningHolder()
        let prepared = holder._apply(.prepare)
        #expect(prepared)
        let cancelledEarly = holder._apply(.cancel)
        #expect(!cancelledEarly)
        #expect(!holder.cancelled && holder.child.opened)
        let began = holder._apply(.begin)
        #expect(began)
        let cancelled = holder._apply(.cancel)
        #expect(cancelled)
        #expect(holder.started && holder.cancelled && holder.child.opened)
        let cancelledAgain = holder._apply(.cancel)
        #expect(!cancelledAgain)
    }
}
