import Foundation
import Testing
import SwiftTLA
@testable import SwiftTLACompiler

struct ProcessTurnContractTests {
    @Test("Pending turns commit separately. Completion advances once and hands the saved value to the next turn.")
    func commitsAndAdvances() throws {
        var machine = try PendingScan.Machine.makeMachine()
        let position = try #require(TLAStateProjection.Token(validating: "pc"))
        let saved = try #require(TLAStateProjection.Token(validating: "saved"))
        for (count, value) in [(1, 1), (2, 3)] {
            let before = machine.snapshot
            #expect(try machine.enabledActions() == [.scan])
            #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.record) }
            #expect(machine.snapshot == before)
            try machine.send(.scan)
            #expect(machine.state.count == count)
            #expect(machine.state.total == 0)
            let projected = try machine.formalProjection(of: machine.snapshot)
            #expect(projected.value(for: position) == .string("Scan"))
            #expect(projected.value(for: saved) == .int(value))
        }
        let scanned = machine.snapshot
        try machine.send(.scan)
        #expect(machine.snapshot != scanned)
        #expect(try machine.enabledActions() == [.record])
        let completed = try machine.formalProjection(of: machine.snapshot)
        #expect(completed.value(for: position) == .string("Record"))
        #expect(completed.value(for: saved) == .int(3))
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
            @Process("Once") static func once() async throws { try await increment() }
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
            @Process("Count") static func countOnce() async throws { try await increment() }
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

    @Test("The second transfer write either commits both changes or reports the unread debit without a successor",
          arguments: [41, Int.max])
    func transferAfterPending(credit: Int) throws {
        typealias Model = ProcessTransfer
        let position = try #require(TLAStateProjection.Token(validating: "pc"))
        var machine = try Model.Machine.makeMachine(.init(credit: credit))
        for (prepared, next) in [(1, "prepare"), (2, "transfer")] {
            let successors = try machine.successors(for: .prepare)
            try #require(successors.count == 1)
            try machine.send(.prepare)
            #expect(machine.snapshot == successors[0].snapshot)
            #expect(machine.state == .init(prepared: prepared, credit: credit))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string(next))
        }

        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.settle) }
        #expect(machine.snapshot == before)
        if credit == 41 {
            let successors = try machine.successors(for: .transfer)
            try #require(successors.count == 1)
            try machine.send(.transfer)
            #expect(machine.snapshot == successors[0].snapshot)
            #expect(machine.state == .init(prepared: 2, debit: 7, credit: 42))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string("settle"))
            try machine.send(.settle)
            #expect(machine.state == .init(prepared: 2, debit: 7, credit: 42, settled: 1))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string("Done"))
            return
        }

        let overflow = NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])
        #expect(throws: overflow) { try machine.send(.transfer) }
        #expect(machine.snapshot == before)
        #expect(machine.state == .init(prepared: 2, credit: .max))
        var context = CheckingContext(registers: try machine.initialCheckingRegisters())
        context.startRecordingOrderedIntAssignmentFailures()
        var successors: [Model.Action] = []
        var failures: [MachineActionEvaluationFailure<Model.Action>] = []
        let found = try machine.visitValidationOutcomes(checking: &context) { action, _ in
            successors.append(action)
            return true
        } onEvaluationFailure: { action, reason in
            failures.append(.init(action: action, reason: reason))
            return true
        }
        #expect(!found)
        #expect(successors.isEmpty)
        #expect(failures == [.init(action: .transfer, reason: overflow)])
        #expect(machine.snapshot == before)

        let observations = try #require(context.orderedIntAssignmentFailures)
        try #require(observations.count == 1)
        #expect(observations[0].actionOrdinal == 1)
        #expect(observations[0].assignmentOrdinal == 2)
        #expect(observations[0].reason == overflow)
        #expect(observations[0].preceding == [7])
    }

    @Test("Pinned TLC sees the same successful transfer and blocked overflow, including the earlier unread debit",
          .enabled(if: pinnedTLCIsInstalled))
    func formalTransferAfterPending() throws {
        let compiled = try compiledFixture(ProcessTransfer.self, in: "ProcessTransferFixtures.swift")
        let rendered = try compiled.render()
        let action = try #require(rendered.actions.first { $0.sourceName == "transfer" })
        let bundle = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        try #require(bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's declared import edges")
            return
        }
        let module = try compiled.program.renderModule()
        let sites = try #require(module.orderedActionFailures[action.emittedBaseName])
        try #require(sites.count == 1)
        let site = sites[0]
        #expect(site.operation == "addition")
        let operands = try #require(site.operands)
        let before = site.predicate.replacingOccurrences(of: "__SwiftTLAOverflowFailure", with: "__SwiftTLAOverflowBefore")
        let integer = ConfiguredInt64.literal
        let probe = "ProcessTransferProbe"
        let source = #"""
        ---- MODULE \#(probe) ----
        EXTENDS \#(bundle.root.name), TLC
        TransferContract ==
            /\ IF pc = "transfer" THEN
                  /\ prepared = \#(integer(2))
                  /\ debit = \#(integer(8))
                  /\ settled = \#(integer(0))
                  /\ IF credit = \#(integer(Int.max)) THEN
                        /\ \#(site.predicate)
                        /\ \#(operands) = <<\#(integer(Int.max)), \#(integer(1))>>
                        /\ \#(before) = <<\#(integer(7))>>
                        /\ ~ENABLED \#(action.emittedBaseName)
                     ELSE /\ ~\#(site.predicate)
                          /\ ENABLED \#(action.emittedBaseName)
               ELSE ~\#(site.predicate)
            /\ IF pc = "settle" \/ pc = "Done" THEN
                  /\ debit = \#(integer(7))
                  /\ credit = \#(integer(42))
                  /\ settled = (IF pc = "Done" THEN \#(integer(1)) ELSE \#(integer(0)))
               ELSE TRUE
        ExpectedStates == TLCGet("stats").distinct = 8
        ====
        """#
        let cfg = """
        INIT Init
        NEXT Next
        CHECK_DEADLOCK FALSE
        INVARIANT TransferContract
        POSTCONDITION ExpectedStates
        """
        let result = try pinnedTLCRun(modules: bundle.files.map { ($0.name, $0.tla) } + [(probe, source)],
            root: probe, cfg: cfg, id: "process-transfer-after-pending", dependencies: imports + [
                .init(importingModule: probe, importedModule: bundle.root.name, structuralPath: [])
            ])
        #expect(result.outcome == .completed, "\(result.output)")
        print("Semantic probe · process-transfer-after-pending · TLC=\(result.outcome)")
    }

    @Test("An interleaved process cannot replace the value returned by another process")
    func interleavedHandoff() throws {
        var machine = try InterleavedTurns.Machine.makeMachine()
        let saved = try #require(TLAStateProjection.Token(validating: "saved"))
        let pc = try #require(TLAStateProjection.Token(validating: "pc"))
        try machine.send(.reserve(process: 1))
        let first = machine.snapshot
        let firstResult = try machine.formalProjection(of: first)
        #expect(firstResult.value(for: saved) == .function([.int(1): .int(1), .int(2): .int(0)]))
        #expect(firstResult.value(for: pc) == .function([.int(1): .string("record"), .int(2): .string("reserve")]))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.send(.record(process: 2)) }
        #expect(machine.snapshot == first)
        try machine.send(.reserve(process: 2))
        let bothResults = try machine.formalProjection(of: machine.snapshot)
        #expect(bothResults.value(for: saved) == .function([.int(1): .int(1), .int(2): .int(2)]))
        #expect(bothResults.value(for: pc) == .function([.int(1): .string("record"), .int(2): .string("record")]))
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
