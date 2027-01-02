import Foundation
import ModelRunSupport
import Testing
import SwiftTLACheckedModel
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLACompilerSupport
import UpstreamParity

@Suite struct NativeExecutionBoundaryTests {
    private let fixture = "NativeExecutionBoundaryFixtures.swift"

    @Test("typed initial selection exhausts the Cartesian domain")
    func initialSelection() throws {
        let initial = try CartesianInitialSelection.initialMachines()
        #expect(Set(initial.map { [$0.left, $0.right] }) == [[1, 3], [1, 4], [2, 3], [2, 4]])
        for lhs in 1...2 {
            for rhs in 3...4 {
                let machine = try CartesianInitialSelection(validating: .init(left: lhs, right: rhs))
                #expect(machine.left == lhs)
                #expect(machine.right == rhs)
            }
        }
        // With no selection, the machine starts from one of the initial states.
        let starts = Set(try CartesianInitialSelection.initialMachines().map(\.snapshot))
        #expect(starts.contains(try CartesianInitialSelection(configuredWith: .init()).snapshot))
        do {
            _ = try CartesianInitialSelection(validating: .init(left: 9, right: 3))
            Issue.record("A selection outside the formal initial domain must fail")
        } catch GeneratedMachineError.invalidInitialState {}

        let records = try GeneratedSwiftRecord.initialMachines()
        #expect(records.count == 1)
        let original = try #require(records.first)
        let state = GeneratedSwiftRecord(packet: original.packet, previousCount: original.previousCount,
            history: original.history, archive: original.archive, lookup: original.lookup, localPacket: original.localPacket)
        #expect(try GeneratedSwiftRecord(validating: state).snapshot == original.snapshot)
        let reordered = GeneratedSwiftRecord(packet: state.packet, previousCount: state.previousCount,
            history: state.history, archive: [.init(count: 1, ready: false), .init(count: 0, ready: false)], lookup: state.lookup,
            localPacket: state.localPacket)
        #expect(reordered == state)
        #expect(try GeneratedSwiftRecord(validating: reordered).snapshot == original.snapshot)
        let wrongPacket = GeneratedSwiftRecord(packet: .init(count: 9, ready: false),
            previousCount: state.previousCount, history: state.history, archive: state.archive, lookup: state.lookup,
            localPacket: state.localPacket)
        let wrongHistory = GeneratedSwiftRecord(packet: state.packet, previousCount: state.previousCount,
            history: [.init(count: 9, ready: false)], archive: state.archive, lookup: state.lookup, localPacket: state.localPacket)
        let wrongArchive = GeneratedSwiftRecord(packet: state.packet, previousCount: state.previousCount,
            history: state.history, archive: [.init(count: 9, ready: false), .init(count: 1, ready: false)], lookup: state.lookup,
            localPacket: state.localPacket)
        #expect(wrongPacket.packet != state.packet)
        #expect(wrongHistory.history != state.history)
        #expect(wrongArchive.archive != state.archive)
        for requested in [wrongPacket, wrongHistory, wrongArchive] {
            #expect(requested != state)
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try GeneratedSwiftRecord(validating: requested)
            }
        }
    }

    @Test("empty initial domains reject both implicit and explicit construction")
    func emptyInitialDomain() throws {
        #expect(try EmptyInitialSelection.initialMachines().isEmpty)
        do {
            _ = try EmptyInitialSelection(configuredWith: .init())
            Issue.record("Empty initial domains cannot construct a machine")
        } catch GeneratedMachineError.noInitialState {}
        do {
            _ = try EmptyInitialSelection(validating: .init(count: 1))
            Issue.record("Explicit selection cannot create a missing initial state")
        } catch GeneratedMachineError.invalidInitialState {}
    }

    @Test("duplicate paths coalesce while distinct hidden control states remain ambiguous")
    func successorIdentity() throws {
        var duplicate = try DuplicateExecutionPaths(configuredWith: .init())
        #expect(try duplicate.enabledActions() == [.advance])
        #expect(try duplicate.successors(for: .advance).count == 1)
        var physical: [DuplicateExecutionPaths] = []
        for _ in 0..<2 {
            try duplicate.visitOutcomes(for: nil) { outcome in
                if case .step(let step) = outcome {
                    _ = try #require(step.branch)
                    physical.append(step.successor.snapshot)
                }
                return true
            }
        }
        #expect(physical.count == 4 && Set(physical).count == 1)
        let checked = try duplicate.successors()
        try #require(checked.count == 1)
        let selected = try #require(checked.first)
        try duplicate.step(.advance)
        #expect(duplicate.snapshot == selected.machine.snapshot)
        #expect(duplicate.count == 1)

        var machine = try HiddenControlAlternatives(configuredWith: .init())
        let before = machine
        let successors = try machine.successors()
        #expect(successors.count == 2)
        #expect(successors.allSatisfy { $0.action == .select })
        #expect(Set(successors.map { $0.machine.snapshot }).count == 2)
        #expect(Set(successors.map { $0.machine.count }) == [0])
        #expect(try machine.enabledActions() == [.select])
        do {
            try machine._step(.select)
            Issue.record("Public equality must not merge distinct hidden control states")
        } catch GeneratedMachineError.ambiguousAction {}
        #expect(machine == before)
        #expect(try machine.enabledActions() == [.select])
    }

    @Test("nested choices after an ordered write retain every generated successor")
    func nestedChoiceSuccessors() throws {
        let initial = try NestedChoiceExecution(configuredWith: .init())
        let successors = try initial.successors(for: .choose)
        #expect(successors.count == 3)
        #expect(successors.allSatisfy { $0.x == 1 })
        #expect(Set(successors.map(\.y)) == [2, 3, 4])
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4)
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions[initial.snapshot]?.count == 3)
        #expect(Set(graph.transitions[initial.snapshot, default: []].map { $0.target.y }) == [2, 3, 4])
    }

    @Test("Generated addition uses checked Swift execution and a matching TLA failure rule")
    func renderedOverflowMatchesGeneratedFailure() throws {
        let turn = try CheckedTurn(machine: CheckedExecutionOverflow.self, in: fixture)
        try expectConfiguredArithmetic(turn, operation: "addition", primitive: "Add", operand: 1)
        #expect(try turn.definition("Spec").contains("WF_vars(advance)"))
        #expect(Int.min == -Int.max - 1)
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)
        let machine = try CheckedExecutionOverflow(configuredWith: .init())
        #expect(try machine.formalCall(for: .advance) == FormalActionCall(name: "advance", arguments: []))
        let initial = try machine.formalProjection(of: machine.snapshot)
        let control = try #require(TLAStateProjection.Token(validating: "position"))
        let countToken = try #require(TLAStateProjection.Token(validating: "count"))
        #expect(initial.entries.count == 2)
        #expect(initial.value(for: control) == .string("advance"))
        #expect(initial.value(for: countToken) == .int(Int.max))
        for checkDeadlock in [false, true] {
            let cfg = try turn.exported.checks.selecting([], checkDeadlock: checkDeadlock)
            #expect(cfg.contains("INVARIANT advance_defined\n"))
            #expect(cfg.contains("CHECK_DEADLOCK \(checkDeadlock ? "TRUE" : "FALSE")\n"))
        }
    }

    @Test("generated subtraction preserves complete transitions and exports its overflow checks")
    func subtractionPreservesGeneratedOutcomes() throws {
        let initial = try CheckedSubtractionOverflow.initialMachines()
        #expect(Set(initial.map(\.count)) == [3, Int.max])
        var successful = try CheckedSubtractionOverflow(validating: .init(count: 3))
        let transitionBefore = successful
        try successful.step(.advance)
        #expect(transitionBefore.count == 3 && successful.count == 4)
        let controlToken = try #require(TLAStateProjection.Token(validating: "position"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        let overflow = try CheckedTurn(machine: CheckedSubtractionOverflow.self, in: fixture)
        try expectConfiguredArithmetic(overflow, operation: "subtraction", primitive: "Subtract", operand: -1)
        let underflow = try CheckedTurn(machine: CheckedSubtractionUnderflow.self, in: fixture)
        try expectConfiguredArithmetic(underflow, operation: "subtraction", primitive: "Subtract", operand: 2)
    }

    // The fixture is a struct model: its turn runs as the author's Swift method, where an overflow stops the process,
    // so this test checks the lowering, a successful step and the export's overflow check, not a native failure.
    @Test("generated multiplication preserves complete transitions and exports its overflow check")
    func multiplicationPreservesGeneratedOutcomes() throws {
        var successful = try CheckedMultiplicationOverflow(validating: .init(count: 3))
        let transitionBefore = successful
        try successful.step(.advance)
        #expect(transitionBefore.count == 3 && successful.count == 6)
        let controlToken = try #require(TLAStateProjection.Token(validating: "position"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        let turn = try CheckedTurn(machine: CheckedMultiplicationOverflow.self, in: "CheckedMultiplicationFixtures.swift")
        try expectConfiguredArithmetic(turn, operation: "multiplication", primitive: "Multiply", operand: 2)
    }

    @Test("nested negation preserves complete state and exports its ordered overflow checks")
    func negationPreservesGeneratedOutcomes() throws {
        #expect(Int.min == -Int.max - 1)
        var successful = try CheckedNestedNegation(validating: .init(count: 3))
        let transitionBefore = successful
        try successful.step(.advance)
        #expect(transitionBefore.count == 3 && successful.count == -2)
        let controlToken = try #require(TLAStateProjection.Token(validating: "position"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        let turn = try CheckedTurn(machine: CheckedNestedNegation.self, in: fixture)
        #expect(try turn.arithmetic("advance") == [.intSubtract, .intNegate])
        let zero = ConfiguredInt64.literal(0)
        let one = ConfiguredInt64.literal(1)
        let subtraction = "__SwiftIntSubtract(count, \(one))"
        let differenceOK = "__SwiftIntCanSubtract(count, \(one))"
        let negationOK = "__SwiftIntCanSubtract(\(zero), \(subtraction))"
        let safe = try turn.definition(turn.safety("advance"))
        #expect(safe.contains("\(differenceOK) /\\ \(negationOK)"))
        let failure = try turn.definition(turn.failure("advance"))
        #expect(failure == "IF \(differenceOK) THEN <<\"integerOverflow.negation\", <<\(subtraction)>>>> "
            + "ELSE <<\"integerOverflow.subtraction\", <<count, \(one)>>>>")
        #expect(turn.bundle.cfg.contains("INVARIANT advance_defined\n"))
        #expect(turn.bundle.cfg.contains("INVARIANT TypeOK\n"))
    }

    @Test("generated TLA export rejects a different target Int width")
    func rejectsCrossWidthExport() throws {
        let turn = try CheckedTurn(source: "@TLAModel struct WidthMismatch { private(set) var value = 0 }",
            declaration: "WidthMismatch")
        let otherWidth = Int.bitWidth == 64 ? 32 : 64
        #expect(throws: TLAModuleBundleIntegrityError.incompatibleIntegerWidth(exported: Int.bitWidth, target: otherWidth)) {
            try turn.exported.comparisonBundle(checking: [], checkDeadlock: false, targetIntegerBitWidth: otherWidth)
        }
    }

    @Test("generated Swift retains valid Int results beyond TLC's integer range")
    func arithmeticAboveTLCIntegerRange() throws {
        var machine = try CheckedExecutionBeyondTLCIntegerRange(configuredWith: .init())
        try machine.step(.advance)
        #expect(machine.count == 2_147_483_648)
    }

    @Test("evidence callback errors do not become model evaluation failures")
    func callbackErrorIsNotModelFailure() throws {
        let machine = try DuplicateExecutionPaths(configuredWith: .init())
        let callbackError = NativeMachineEvaluationError.integerOverflow(.addition, operands: [1, 2])
        var modelFailureEvents = 0
        #expect(throws: callbackError) {
            _ = try CheckerRun.run(initialMachines: [machine], maximumStates: 3,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                if case .evaluationFailure = event { modelFailureEvents += 1 }
                if case .edge = event { throw callbackError }
            }
        }
        #expect(modelFailureEvents == 0)
    }

    @Test("invariant violations remain executable and observable")
    func invariantsAreObservations() throws {
        var machine = try ReachableInvariantFailure(configuredWith: .init())
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        try machine.step(.advance)
        #expect(machine.count == 1)
        #expect(try machine.violatedInvariants(atLevel: 2) == [.Zero])
    }
}

extension NativeExecutionBoundaryTests {

    private func expectConfiguredArithmetic(
        _ turn: CheckedTurn, operation: String, primitive: String, operand: Int
    ) throws {
        let model = turn.checked
        #expect(model.fields.map(\.name.swift) == ["count", "position"])
        let process = try #require(model.processes.first)
        #expect(process.positions.cases.map(\.text) == ["advance", "Done"])
        #expect(process.steps == [0])
        let action = try #require(model.actions.first)
        #expect(model.actions.count == 1 && action.name.swift == "advance")
        #expect(action.parameters.isEmpty)
        try #require(action.body.count == 3)
        guard case .when(let waiting, _) = action.body[0],
              case .apply(.equal, let test) = waiting.kind,
              case .field(let controlRead) = test[0].kind, case .enumCase(0, _) = test[1].kind,
              case .assign(let target, let value, _) = action.body[1],
              case .apply(let operationID, let parts) = value.kind,
              case .field(let source) = parts[0].kind,
              case .assign(let controlWrite, let next, _) = action.body[2],
              case .enumCase(1, _) = next.kind else {
            Issue.record("Expected an entry guard, one arithmetic write and a move to the finished position")
            return
        }
        let operations: [String: Op] = ["addition": .intAdd, "subtraction": .intSubtract, "multiplication": .intMultiply]
        #expect(operationID == operations[operation])
        #expect(controlRead == process.position && controlWrite == process.position)
        #expect(source == target && target.index == 0)
        try #require(parts.count == 2)
        if operand == -1 {
            guard case .apply(.intNegate, let number) = parts[1].kind else {
                Issue.record("Expected the signed literal -1")
                return
            }
            #expect(number.map(\.kind) == [.int(1)])
        } else {
            #expect(parts[1].kind == .int(operand))
        }
        #expect((test + [parts[0], next]).allSatisfy { $0.children.isEmpty })
        #expect(try turn.definition(turn.action("Terminating")).contains(#"position = "Done""#))
        try #require(turn.bundle.usesConfiguredInt64)
        let word = ConfiguredInt64.literal(operand)
        let allowed = try turn.safety("advance")
        let safe = "__SwiftIntCan\(primitive)(count, \(word))"
        #expect(try turn.definition(allowed) == "position = \"advance\" => \(safe)")
        let body = try turn.definition("advance")
        #expect(body.hasPrefix("IF \(allowed) THEN"))
        #expect(body.hasSuffix("ELSE FALSE"))
        #expect(body.contains(#"position = "advance""#))
        #expect(body.contains("count' = __SwiftInt\(primitive)(count, \(word))"))
        #expect(body.contains(#"position' = "Done""#))
        let report = try turn.definition(turn.failure("advance"))
        #expect(report == "<<\"integerOverflow.\(operation)\", <<count, \(word)>>>>")
        #expect(try turn.definition("TypeOK").contains("__SwiftIntInRange(count)"))
        #expect(Set(turn.exported.checks.invariants.map(\.text)) == ["advance_defined", "TypeOK"])
    }
}

#if os(macOS) || os(Linux)
extension NativeExecutionBoundaryTests {
    @Test("an addition past Int.max stops the process when the machine takes the step")
    func additionOverflowStopsOnSend() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedExecutionOverflow(configuredWith: .init())
            guard machine.count == .max else { return }
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("an addition past Int.max stops the process when a check explores the step")
    func additionOverflowStopsDuringChecking() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let machine = try CheckedExecutionOverflow(configuredWith: .init())
            guard machine.count == .max else { return }
            try atTrap {
                try CheckerRun.run(initialMachines: [machine], maximumStates: 2,
                    checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { _ in }
            }
        })
    }

    @Test("a subtraction past either Int bound stops the process")
    func subtractionOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedSubtractionOverflow(validating: .init(count: Int.max))
            guard machine.count == .max else { return }
            try atTrap { try machine.step(.advance) }
        })
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedSubtractionUnderflow(configuredWith: .init())
            guard machine.count == -Int.max else { return }
            try atTrap { try machine.step(.advance) }
        })
    }

    @Test("negating Int.min stops the process")
    func negationOverflowStops() async {
        expectTrap(.overflow, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = try CheckedNestedNegation(validating: .init(count: -Int.max))
            guard machine.count == -Int.max else { return }
            try atTrap { try machine.step(.advance) }
        })
    }
}
#endif
