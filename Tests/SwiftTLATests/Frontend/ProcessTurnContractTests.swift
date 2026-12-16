import Foundation
import Testing
import SwiftTLA
@testable import SwiftTLACompiler

struct ProcessTurnContractTests {
    @Test("Pending turns commit separately. Completion advances once and hands the saved value to the next turn.")
    func commitsAndAdvances() throws {
        var machine = try PendingScan.Machine.makeMachine()
        for count in 1...2 {
            let before = machine.snapshot
            #expect(try machine.enabledActions() == [.scan])
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.record) }
            #expect(machine.snapshot == before)
            try machine.send(.scan)
            #expect(machine.state.count == count)
            #expect(machine.state.total == 0)
        }
        let scanned = machine.snapshot
        try machine.send(.scan)
        #expect(machine.snapshot != scanned)
        #expect(try machine.enabledActions() == [.record])
        try machine.send(.record)
        #expect(machine.state.total == 3)
        let graph = try PendingScan.Machine.ValidationScenario.run("Scan", checking: [.FinalTotal]).explore(maximumStates: 6)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 5)
    }

    @Test("An independent action cannot be an awaited process turn")
    func rejectsAwaitedIndependentAction() {
        let source = """
        @TLAModel struct AwaitedAction {
            var value = 0
            @Process("Once") mutating func once() async { await increment() }
            @Action("Increment") mutating func increment() { value += 1 }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "AwaitedAction")
            Issue.record("An independent action was accepted as an awaited turn")
        } catch {
            #expect(String(describing: error).contains("Remove @Action from process steps"))
        }
    }

    @Test("An early return inside a branch must not fall through to a later write")
    func rejectFallthrough() {
        let source = """
        @TLAModel struct EarlyExit {
            var count = 0
            @Process("Count") mutating func countOnce() async { await increment() }
            mutating func increment() -> Progress<Void> {
                if count == 0 { return .pending }
                count += 1
                return .completed()
            }
        }
        """
        do {
            _ = try CompiledModel(source: source, declarationNamed: "EarlyExit")
            Issue.record("Unexpectedly scheduled a write after a conditional return")
        } catch {
            #expect(String(describing: error).contains("end of each branch"))
        }
    }

    @Test("An overflow rolls back this turn's writes and position but keeps the previous turn")
    func rollbackOnFailure() throws {
        var machine = try FailingTurn.Machine.makeMachine()
        try machine.send(.prepare)
        let before = machine.snapshot
        #expect(machine.state.prepared)
        #expect(!machine.state.started)
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.increment)
        }
        #expect(machine.snapshot == before)
    }

    @Test("An interleaved process cannot replace the value returned by another process")
    func interleavedHandoff() throws {
        var machine = try InterleavedTurns.Machine.makeMachine()
        try machine.send(.reserve(process: 1))
        let first = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.record(process: 2)) }
        #expect(machine.snapshot == first)
        try machine.send(.reserve(process: 2))
        try machine.send(.record(process: 1))
        #expect(machine.state.total == 1)
        try machine.send(.record(process: 2))
        #expect(machine.state.total == 3)
    }

    @Test("The compiler rejects a process that can overwrite a peer's pending result")
    func rejectSharedResultSlot() throws {
        let source = try String(contentsOf: testSourceFile("ProcessTurnFixtures.swift"), encoding: .utf8)
        let changed = source.replacingOccurrences(of: "saved[id] = count", with: "saved[1] = count")
        try #require(source != changed)
        _ = try CompiledModel(source: source, declarationNamed: "InterleavedTurns")
        do {
            _ = try CompiledModel(source: changed, declarationNamed: "InterleavedTurns")
            Issue.record("A process may not overwrite another process's saved result")
        } catch {
            #expect(String(describing: error).contains("outside its own process slot"))
        }
    }
}
