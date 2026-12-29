import Foundation
import SharedTypeFixtures
import ModelRunSupport
import Testing
import SwiftTLA
import SwiftTLACheckedModel
import SwiftTLAGateCore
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
            #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try machine.step(.record) }
            #expect(machine.snapshot == before)
            try machine.step(.scan)
            #expect(machine.state.count == count)
            #expect(machine.state.total == 0)
            let projected = try machine.formalProjection(of: machine.snapshot)
            #expect(projected.value(for: position) == .string("Scan"))
            #expect(projected.value(for: saved) == .int(value))
        }
        let scanned = machine.snapshot
        try machine.step(.scan)
        #expect(machine.snapshot != scanned)
        #expect(try machine.enabledActions() == [.record])
        let completed = try machine.formalProjection(of: machine.snapshot)
        #expect(completed.value(for: position) == .string("Record"))
        #expect(completed.value(for: saved) == .int(3))
        try machine.step(.record)
        #expect(machine.state.total == 3)
        let graph = try CheckRequest<PendingScan.Machine>("Scan", checking: [.FinalTotal]).explore(maximumStates: 6)
        #expect(graph.safetyViolations.isEmpty)
        #expect(graph.transitions.count == 5)
    }

    @Test("An independent action cannot be an awaited process turn")
    func rejectsAwaitedIndependentAction() throws {
        let source = """
        @TLAModel struct AwaitedAction {
            private(set) var value = 0
            @TLAName("Once") @Process private static func once() async throws { try await increment() }
            @TLAName("Increment") @Action mutating func increment() { value += 1 }
        }
        """
        let message = "The process step `once` calls the @Action `increment`, so one step of the shipped machine is two steps of the checked one. "
            + "Move the shared work into a private method that is not an @Action, and call that."
        let rejected = Gate.check(source: source, file: "AwaitedAction.swift")
        #expect(rejected.models.isEmpty)
        #expect(rejected.diagnostics.map(\.message) == [message])
        let diagnostic = try #require(throws: SourceParseDiagnostic.self) {
            _ = try CompiledModel(source: source, declarationNamed: "AwaitedAction")
        }
        #expect(diagnostic.message == message)

        let valid = source.replacingOccurrences(of: "@Action mutating", with: "@Step private mutating")
        let accepted = Gate.check(source: valid, file: "AwaitedAction.swift")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let model = try #require(accepted.models.first)
        let process = try #require(model.processes.first)
        let plan = try #require(process.plan)
        #expect(plan.turns.map(\.action) == ["Increment"])
        #expect(process.steps.count == 1)
        let compiled = try CompiledModel(source: valid, declarationNamed: "AwaitedAction")
        #expect(try !compiled.nativeMembers().isEmpty)
    }

    @Test("An early return inside a branch must not fall through to a later write")
    func preventsFallthrough() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedEarlyExit.Machine.initialMachines(), maximumStates: 4)
        #expect(Set(graph.initialStates.map(\.state.count)) == [0, 1])
        try #require(graph.transitions.count == 3)
        for (start, edges) in graph.transitions {
            // At zero the step waits for ever: a pending turn that changes nothing is no edge.
            if start.state.count == 0 {
                #expect(edges.isEmpty)
                continue
            }
            try #require(edges.count == 1)
            let edge = try #require(edges.first)
            if start.state.count == 1 {
                #expect(edge.action == .increment)
                #expect(edge.target.state.count == 2)
            } else {
                #expect(edge.action == .Terminating)
                #expect(edge.target == start)
            }
        }
    }

    @Test("Each path must return exactly once", arguments: [
        ("if count == 0 { return .pending }; count += 1", "This way through the step returns nothing."),
        ("return .pending; count += 1", "No statements may follow a return.")
    ])
    func rejectsInvalidReturns(_ body: String, _ diagnostic: String) {
        let source = """
        @TLAModel struct EarlyExit {
            private(set) var count = 0
            @TLAName("Count") @Process private static func countOnce() async throws { try await increment() }
            @Step private mutating func increment() -> Progress<Void> { \(body) }
        }
        """
        let result = Gate.check(source: source, file: "EarlyExit.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message == diagnostic })
        do {
            _ = try CompiledModel(source: source, declarationNamed: "EarlyExit")
            Issue.record("Unexpectedly scheduled a turn with an invalid return")
        } catch {
            #expect(String(describing: error).contains(diagnostic))
        }
    }

    @Test("The second transfer write commits both changes after the pending turn")
    func transferAfterPending() throws {
        typealias Model = ProcessTransfer
        let credit = 41
        let position = try #require(TLAStateProjection.Token(validating: "pc"))
        var machine = try Model.Machine.makeMachine(.init(credit: credit))
        for (prepared, next) in [(1, "prepare"), (2, "transfer")] {
            let successors = try machine.successors(for: .prepare)
            try #require(successors.count == 1)
            try machine.step(.prepare)
            #expect(machine.snapshot == successors[0].snapshot)
            #expect(machine.state == .init(prepared: prepared, credit: credit))
            #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string(next))
        }

        let before = machine.snapshot
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try machine.step(.settle) }
        #expect(machine.snapshot == before)
        let successors = try machine.successors(for: .transfer)
        try #require(successors.count == 1)
        try machine.step(.transfer)
        #expect(machine.snapshot == successors[0].snapshot)
        #expect(machine.state == .init(prepared: 2, debit: 7, credit: 42))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string("settle"))
        try machine.step(.settle)
        #expect(machine.state == .init(prepared: 2, debit: 7, credit: 42, settled: 1))
        #expect(try machine.formalProjection(of: machine.snapshot).value(for: position) == .string("Done"))
    }

    #if os(macOS) || os(Linux)
    /// From a credit of `Int.max` the transfer turn's `credit += 1` overflows in the author's step, which stops the
    /// process: the check catches the stop in a child process.
    @Test("The transfer turn's overflow stops the process")
    func transferOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try ProcessTransfer.Machine.makeMachine(.init(credit: .max))
            try machine.step(.prepare)
            try machine.step(.prepare)
            guard machine.state.prepared == 2, machine.state.credit == .max else { return }
            try atTrap { try machine.step(.transfer) }
        })
    }
    #endif

    @Test("Pinned TLC sees the same successful transfer and blocked overflow, including the earlier unread debit",
          .enabled(if: pinnedTLCIsInstalled))
    func formalTransferAfterPending() throws {
        let turn = try CheckedTurn(machine: ProcessTransfer.Machine.self, in: "ProcessTransferFixtures.swift")
        let action = try turn.action("transfer")
        let bundle = turn.bundle
        try #require(bundle.usesConfiguredInt64)
        guard case let .compiled(_, _, imports) = bundle.provenance else {
            Issue.record("Expected the compiler's declared import edges")
            return
        }
        let safe = try turn.safety("transfer")
        let failure = try turn.failure("transfer")
        let before = try turn.before("transfer")
        let integer = ConfiguredInt64.literal
        let probe = "ProcessTransferProbe"
        let source = #"""
        ---- MODULE \#(probe) ----
        EXTENDS \#(bundle.root.name), TLC
        TransferContract ==
            /\ IF position = "transfer" THEN
                  /\ prepared = \#(integer(2))
                  /\ debit = \#(integer(8))
                  /\ settled = \#(integer(0))
                  /\ IF credit = \#(integer(Int.max)) THEN
                        /\ ~\#(safe)
                        /\ \#(failure) = <<"integerOverflow.addition", <<\#(integer(Int.max)), \#(integer(1))>>>>
                        /\ \#(before) = <<\#(integer(7))>>
                        /\ ~ENABLED \#(action)
                     ELSE /\ \#(safe)
                          /\ ENABLED \#(action)
               ELSE \#(safe)
            /\ IF position = "settle" \/ position = "Done" THEN
                  /\ debit = \#(integer(7))
                  /\ credit = \#(integer(42))
                  /\ settled = (IF position = "Done" THEN \#(integer(1)) ELSE \#(integer(0)))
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
        try machine.step(.reserve(process: 1))
        let first = machine.snapshot
        let firstResult = try machine.formalProjection(of: first)
        #expect(firstResult.value(for: saved) == .function([.int(1): .int(1), .int(2): .int(0)]))
        #expect(firstResult.value(for: pc) == .function([.int(1): .string("record"), .int(2): .string("reserve")]))
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process is not at this step")) { try machine.step(.record(process: 2)) }
        #expect(machine.snapshot == first)
        try machine.step(.reserve(process: 2))
        let bothResults = try machine.formalProjection(of: machine.snapshot)
        #expect(bothResults.value(for: saved) == .function([.int(1): .int(1), .int(2): .int(2)]))
        #expect(bothResults.value(for: pc) == .function([.int(1): .string("record"), .int(2): .string("record")]))
        try machine.step(.record(process: 1))
        #expect(machine.state.total == 1)
        try machine.step(.record(process: 2))
        #expect(machine.state.total == 3)
    }

    @Test("A peer can overwrite the source entry but cannot replace the returned result")
    func preservesSharedResultSlot() throws {
        let graph = try ReachabilityGraph(initialMachines: CheckedSharedSource.Machine.initialMachines(), maximumStates: 20)
        let terminal = graph.transitions.filter { $0.value.contains { $0.action == .Terminating } }
        // Member 2 always contributes zero. Member 1 contributes its own reservation number.
        #expect(Set(terminal.keys.map { $0.state.total }) == [1, 2])
        var machine = try CheckedSharedSource.Machine.makeMachine()
        try machine.step(.reserve(process: 1))
        try machine.step(.reserve(process: 2))
        #expect(machine.state.saved[1] == 2)
        try machine.step(.record(process: 1))
        #expect(machine.state.total == 1)
    }

    @Test("A linked call does not discard the isolated return slot of a process family")
    func linkedCallPreservesPrivateStorage() throws {
        let source = try String(contentsOf: testSourceFile("ProcessTurnFixtures.swift"), encoding: .utf8)
        let procedure = source.replacingOccurrences(of: "try await record(id, value: contribution)",
            with: "try await record(id, value: contribution)\n        try await finish()")
            .replacingOccurrences(of: "    @Step private mutating func reserve", with: """
                private func finish() async throws { try await check() }
                @Step private func check() throws { try #when(NestedInnerLibrary.inner(false)) }
                @Step private mutating func reserve
            """)
        let changed = procedure.replacingOccurrences(of: "saved[id] = count", with: "saved[1] = count")
        try #require(procedure != changed)
        let library = try String(contentsOf: testSourceFile("../SharedTypeFixtures/NestedLibraries.swift"), encoding: .utf8)
        for input in [procedure, changed] {
            let model = try CompiledModel(source: input, declarationNamed: "InterleavedTurns", linked: [NestedInnerLibrary.self])
            _ = try model.nativeMembers()
            let result = Gate.check(sources: [("ProcessTurnFixtures.swift", input), ("NestedLibraries.swift", library)])
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            let checked = try #require(result.models.first { $0.name.swift == "InterleavedTurns" })
            let plan = try #require(checked.processes.first?.plan)
            #expect(plan.turns.compactMap(\.frame?.procedure) == ["finish"])
            #expect(plan.locals.map(\.name) == ["contribution"])
            let record = try #require(checked.actions.first { $0.name.swift == "record" })
            let body = checked.dump(of: record)
            #expect(body.contains("let contribution = optionalUnwrap(dictValue(process.contribution, id))"))
            #expect(body.contains("let value = contribution"))
            #expect(body.contains("assign total = intAdd(total, value)"))
        }
    }
}
