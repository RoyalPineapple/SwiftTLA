import Testing
@testable import SwiftTLA

/// Generated traversal works on a copy of the caller's context. Every exit must hand the registers back.
struct CheckingRegisterRestorationTests {
    private typealias Machine = RegisterSensitiveBoundary.Machine
    private typealias Context = CheckingContext<Machine.CheckingRegisters>
    private struct CallbackFailure: Error {}

    private func machine(failing: Bool = false) throws -> Machine {
        try Machine.makeMachine(configuration: .init(failAtBoundary: failing))
    }

    private func context(for machine: Machine, visits: Int = 0) throws -> Context {
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        try context.advanceLevel()
        context.registers.visits = visits
        return context
    }

    private func advanced(_ start: Machine) throws -> Machine {
        var scratch = try context(for: start)
        return try #require(try start.successors(for: .advance, checking: &scratch).first)
    }

    @Test("Registers written before an early stop reach the caller")
    func retainsRegistersAfterEarlyStop() throws {
        let start = try machine()
        var whole = try context(for: start, visits: 30)
        var actions: [RegisterSensitiveBoundary.Action] = []
        let stopped = try start.visitSuccessors(checking: &whole) { action, _ in
            actions.append(action)
            return false
        }
        #expect(stopped)
        #expect(actions == [.advance])
        #expect(whole.registers.visits == 1)

        var selected = try context(for: start, visits: 30)
        let found = try start.visitSuccessors(for: .advance, checking: &selected) { _ in false }
        #expect(found)
        #expect(selected.registers.visits == 1)
    }

    @Test("Registers written before a callback failure reach the caller with that failure")
    func retainsRegistersAfterCallbackFailure() throws {
        let start = try machine()
        var whole = try context(for: start, visits: 30)
        #expect(throws: CallbackFailure.self) {
            try start.visitSuccessors(checking: &whole) { _, _ in throw CallbackFailure() }
        }
        #expect(whole.registers.visits == 1)

        var outcomes = try context(for: start, visits: 30)
        #expect(throws: CallbackFailure.self) {
            try start.visitValidationOutcomes(checking: &outcomes, { _, _ in throw CallbackFailure() },
                onEvaluationFailure: { _, _ in true })
        }
        #expect(outcomes.registers.visits == 1)

        var selected = try context(for: start, visits: 30)
        #expect(throws: CallbackFailure.self) {
            try start.visitSuccessors(for: .advance, checking: &selected) { _ in throw CallbackFailure() }
        }
        #expect(selected.registers.visits == 1)
    }

    @Test("A model failure keeps its action, and each route keeps the write that came first")
    func retainsRegistersAfterModelFailure() throws {
        // The divisor is visits + level - 4. The action first raises two visits to three, and the level is one.
        let source = try advanced(machine(failing: true))
        let expected = MachineActionEvaluationFailure(action: RegisterSensitiveBoundary.Action.divide, reason: .divisionByZero)
        var thrown = try context(for: source, visits: 2)
        #expect(throws: expected) {
            try source.visitSuccessors(checking: &thrown) { _, _ in true }
        }
        #expect(thrown.registers.visits == 3)

        var reported = try context(for: source, visits: 2)
        var failures: [MachineActionEvaluationFailure<RegisterSensitiveBoundary.Action>] = []
        let found = try source.visitValidationOutcomes(checking: &reported, { _, _ in true }, onEvaluationFailure: { action, reason in
            failures.append(.init(action: action, reason: reason))
            return true
        })
        #expect(!found)
        #expect(failures == [expected])
        #expect(reported.registers.visits == 3)

        var arrival = try context(for: source, visits: 2)
        #expect(throws: expected) { try source._checkArrivalEvaluation(checking: &arrival) }
        #expect(arrival.registers.visits == 3)
    }

    @Test("A traversal nested in a callback keeps its own registers")
    func separatesNestedTraversal() throws {
        let start = try machine()
        var outer = try context(for: start, visits: 30)
        var inner = try context(for: start, visits: 40)
        var receipts: [Int] = []
        _ = try start.visitSuccessors(checking: &outer) { action, successor in
            if action == .advance {
                _ = try successor.visitSuccessors(checking: &inner) { _, _ in true }
            } else {
                receipts.append(successor.state.receipt)
            }
            return true
        }
        #expect(inner.registers.visits == 41)
        #expect(outer.registers.visits == 1)
        #expect(receipts == [1])
    }
}
