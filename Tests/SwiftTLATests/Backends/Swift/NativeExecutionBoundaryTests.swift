import CompilerFixtures
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler
import SwiftTLACompilerSupport
import SwiftTLAMacros
import UpstreamParity

@TLAModel(.fixture)
private enum CartesianInitialSelection {
    @_FixtureState struct State {
        var left: Int
        var right: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CartesianInitialSelection") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                left: .oneOf(Where(Set<Int>([0, 1, 2])) { value in value > 0 }),
                right: .oneOf(IntRange(3, through: 4)))
            Algorithm("cartesianInitialSelection", label: "CartesianInitialSelection") {
                Do(Action.advance) { Assign(state.left, to: state.left + state.right) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum EmptyInitialSelection {
    @_FixtureState struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "EmptyInitialSelection") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(Where(Set<Int>([1])) { value in value < 0 }))
            Algorithm("emptyInitialSelection", label: "EmptyInitialSelection") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum DuplicateExecutionPaths {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DuplicateExecutionPaths") { state in
            Algorithm("duplicateExecutionPaths", label: "DuplicateExecutionPaths") {
                Do(Action.advance) {
                    Either { Assign(state.count, to: 1) } or: { Assign(state.count, to: 1) }
                }
            }
        }
    }
}

@TLAModel(.fixture)
private enum NestedChoiceExecution {
    @_FixtureState struct State {
        var x: Int = 0
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedChoiceExecution") { state in
            Algorithm("nestedChoiceExecution", label: "NestedChoiceExecution") {
                Do(Action.choose, when: state.x == 0) {
                    Assign(state.x, to: 1)
                    Either {
                        Either { Assign(state.y, to: 2) } or: { Assign(state.y, to: 3) }
                    } or: {
                        Assign(state.y, to: 4)
                    }
                }
            }
        }
    }
}

@TLAModel(.fixture)
private enum HiddenControlAlternatives {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case select
        case left
        case right
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HiddenControlAlternatives") { state in
            Algorithm("hiddenControlAlternatives", label: "HiddenControlAlternatives") {
                Do(Action.select) {
                    Either { Goto(Action.left) } or: { Goto(Action.right) }
                }
                Do(Action.left) { Assign(state.count, to: 1) }
                Do(Action.right) { Assign(state.count, to: 2) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum CheckedExecutionOverflow {
    @_FixtureState struct State {
        var count: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedExecutionOverflow") { state in
            Algorithm("checkedExecutionOverflow", label: "CheckedExecutionOverflow") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum CheckedSubtractionOverflow {
    @_FixtureState struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedSubtractionOverflow") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(Set<Int>([3, 9_223_372_036_854_775_807])))
            Algorithm("algorithm", label: "CheckedSubtractionOverflow") {
                Do(Action.advance) { Assign(state.count, to: state.count - (-1)) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum CheckedSubtractionUnderflow {
    @_FixtureState struct State {
        var count: Int = -9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedSubtractionUnderflow") { state in
            Algorithm("algorithm", label: "CheckedSubtractionUnderflow") {
                Do(Action.advance) { Assign(state.count, to: state.count - 2) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum CheckedNestedNegation {
    @_FixtureState struct State {
        var count: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedNestedNegation") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                count: .oneOf(Set<Int>([3, -9_223_372_036_854_775_807])))
            Algorithm("algorithm", label: "CheckedNestedNegation") {
                Do(Action.advance) { Assign(state.count, to: -(state.count - 1)) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum CheckedExecutionBeyondTLCIntegerRange {
    @_FixtureState struct State {
        var count: Int = 2_147_483_647
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedExecutionBeyondTLCIntegerRange") { state in
            Algorithm("algorithm", label: "CheckedExecutionBeyondTLCIntegerRange") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
        }
    }
}

@TLAModel(.fixture)
private enum ReachableInvariantFailure {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ReachableInvariantFailure") { state in
            Algorithm("reachableInvariantFailure", label: "ReachableInvariantFailure") {
                Do(Action.advance) { Assign(state.count, to: 1) }
                Invariant("Zero") { state.count == 0 }
            }
        }
    }
}

@Suite struct NativeExecutionBoundaryTests {
    @Test("typed initial selection exhausts the Cartesian domain")
    func initialSelection() throws {
        let initial = try CartesianInitialSelection.Machine.initialMachines()
        #expect(Set(initial.map { [$0.state.left, $0.state.right] }) == [[1, 3], [1, 4], [2, 3], [2, 4]])
        for lhs in 1...2 {
            for rhs in 3...4 {
                let machine = try CartesianInitialSelection.Machine.makeMachine(.init(left: lhs, right: rhs))
                #expect(machine.state.left == lhs)
                #expect(machine.state.right == rhs)
            }
        }
        do {
            _ = try CartesianInitialSelection.Machine.makeMachine()
            Issue.record("Multiple initial states require explicit selection")
        } catch GeneratedMachineError.ambiguousInitialState {}
        do {
            _ = try CartesianInitialSelection.Machine.makeMachine(.init(left: 9, right: 3))
            Issue.record("A selection outside the formal initial domain must fail")
        } catch GeneratedMachineError.invalidInitialState {}

        let records = try GeneratedSwiftRecord.Machine.initialMachines()
        #expect(records.count == 1)
        let original = try #require(records.first)
        let state = original.state
        #expect(try GeneratedSwiftRecord.Machine.makeMachine(state).snapshot == original.snapshot)
        let reordered = GeneratedSwiftRecord.State(packet: state.packet, previousCount: state.previousCount,
            history: state.history, archive: [.init(count: 1, ready: false), .init(count: 0, ready: false)], lookup: state.lookup)
        #expect(reordered == state)
        #expect(try GeneratedSwiftRecord.Machine.makeMachine(reordered).snapshot == original.snapshot)
        let wrongPacket = GeneratedSwiftRecord.State(packet: .init(count: 9, ready: false),
            previousCount: state.previousCount, history: state.history, archive: state.archive, lookup: state.lookup)
        let wrongHistory = GeneratedSwiftRecord.State(packet: state.packet, previousCount: state.previousCount,
            history: [.init(count: 9, ready: false)], archive: state.archive, lookup: state.lookup)
        let wrongArchive = GeneratedSwiftRecord.State(packet: state.packet, previousCount: state.previousCount,
            history: state.history, archive: [.init(count: 9, ready: false), .init(count: 1, ready: false)], lookup: state.lookup)
        #expect(wrongPacket.packet != state.packet)
        #expect(wrongHistory.history != state.history)
        #expect(wrongArchive.archive != state.archive)
        for requested in [wrongPacket, wrongHistory, wrongArchive] {
            #expect(requested != state)
            #expect(throws: GeneratedMachineError.invalidInitialState) {
                try GeneratedSwiftRecord.Machine.makeMachine(requested)
            }
        }
    }

    @Test("empty initial domains reject both implicit and explicit construction")
    func emptyInitialDomain() throws {
        #expect(try EmptyInitialSelection.Machine.initialMachines().isEmpty)
        do {
            _ = try EmptyInitialSelection.Machine.makeMachine()
            Issue.record("Empty initial domains cannot construct a machine")
        } catch GeneratedMachineError.noInitialState {}
        do {
            _ = try EmptyInitialSelection.Machine.makeMachine(.init(count: 1))
            Issue.record("Explicit selection cannot create a missing initial state")
        } catch GeneratedMachineError.invalidInitialState {}
    }

    @Test("duplicate paths coalesce while distinct hidden control states remain ambiguous")
    func successorIdentity() throws {
        var duplicate = try DuplicateExecutionPaths.Machine.makeMachine()
        #expect(try duplicate.enabledActions() == [.advance])
        #expect(try duplicate.successors(for: .advance).count == 1)
        #expect(DuplicateExecutionPaths.Machine.authoredBranchLocations.isEmpty)
        var context = CheckingContext(registers: try duplicate.initialCheckingRegisters())
        context.startRecordingBranchYields()
        let checked = try duplicate.successors(checking: &context)
        _ = try duplicate.successors(checking: &context)
        let invocation = [NativeBranchYield(arm: nil, retained: true), .init(arm: nil, retained: false)]
        #expect(context.finishRecordingBranchYields() == invocation + invocation)
        try #require(checked.count == 1)
        let selected = try #require(checked.first)
        try duplicate.send(.advance)
        #expect(duplicate.snapshot == selected.machine.snapshot)
        #expect(duplicate.state.count == 1)

        var machine = try HiddenControlAlternatives.Machine.makeMachine()
        let before = machine.state
        let successors = try machine.successors()
        #expect(successors.count == 2)
        #expect(successors.allSatisfy { $0.action == .select })
        #expect(Set(successors.map { $0.machine.snapshot }).count == 2)
        #expect(Set(successors.map { $0.machine.state.count }) == [0])
        #expect(try machine.enabledActions() == [.select])
        do {
            try machine.send(.select)
            Issue.record("Public equality must not merge distinct hidden control states")
        } catch GeneratedMachineError.ambiguousAction {}
        #expect(machine.state == before)
        #expect(try machine.enabledActions() == [.select])
    }

    @Test("nested choices after an ordered write retain every generated successor")
    func nestedChoiceSuccessors() throws {
        let initial = try NestedChoiceExecution.Machine.makeMachine()
        let successors = try initial.successors(for: .choose)
        #expect(successors.count == 3)
        #expect(successors.allSatisfy { $0.state.x == 1 })
        #expect(Set(successors.map(\.state.y)) == [2, 3, 4])
        let graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 4)
        #expect(graph.transitions.count == 4)
        #expect(graph.transitions[initial.snapshot]?.count == 3)
        #expect(Set(graph.transitions[initial.snapshot, default: []].map { $0.target.state.y }) == [2, 3, 4])
    }

    @Test("checked arithmetic failure is transactional across dispatch and exploration")
    func arithmeticFailureIsTransactional() throws {
        var machine = try CheckedExecutionOverflow.Machine.makeMachine()
        let before = machine.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.successors(for: .advance)
        }
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.isEnabled(.advance)
        }
        #expect(throws: MachineActionEvaluationFailure<CheckedExecutionOverflow.Action>(
            action: .advance, reason: .integerOverflow(.addition, operands: [Int.max, 1]))) {
            try ReachabilityGraph(initialMachines: [machine], maximumStates: 2)
        }
        var observedFailure = false
        let outcome = try MachineValidator.run(initialMachines: [machine], maximumStates: 2,
            checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
            if case .evaluationFailure(let source, let action, let reason) = event {
                observedFailure = true
                #expect(source == 0)
                #expect(action == .advance)
                #expect(reason == .integerOverflow(.addition, operands: [Int.max, 1]))
            }
        }
        #expect(observedFailure)
        if case .evaluationFailure(let reason) = outcome.completion {
            #expect(reason == .integerOverflow(.addition, operands: [Int.max, 1]))
        } else {
            Issue.record("Expected a typed model evaluation failure")
        }
        #expect(outcome.initialStates == 1 && outcome.states == 1 && outcome.edges == 0)
        for _ in 0..<2 {
            #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
                try machine.send(.advance)
            }
            #expect(machine.snapshot == before)
        }
    }

    @Test("Generated addition uses checked Swift execution and a matching TLA failure rule")
    func renderedOverflowMatchesGeneratedFailure() throws {
        let compiled = try syntaxSpecification(CheckedExecutionOverflow.self, in: "NativeExecutionBoundaryTests.swift")
        let count = try #require(compiled.layout.variables.first { $0.declaration.name == "count" })
        let pc = try #require(compiled.layout.variables.first { $0.declaration.name == "pc" })
        let advance = try #require(compiled.layout.controlLocations.first { $0.renderedName == "advance" })
        let done = try #require(compiled.layout.controlLocations.first { $0.renderedName == "Done" })
        let actions = compiled.semantics.behavior.actions
        let compiledAction = try #require(actions.first)
        #expect(compiled.layout.variables.count == 2)
        #expect(compiled.layout.controlLocations.count == 2)
        try #require(actions.count == 2)
        #expect(compiledAction.renderedName == "advance")
        #expect(!compiledAction.isTermination)
        #expect(compiledAction.bindings.isEmpty)
        #expect(actions[1].isTermination)
        guard case .and(.guard_(let controlGuard), let body) = compiledAction.body,
              case .equal = controlGuard.operation, controlGuard.children.count == 2,
              case .stateVariable(let controlRead) = controlGuard.children[0].operation,
              case .controlLocation(let start) = controlGuard.children[1].operation else {
            Issue.record("The authored step no longer lowers to the proved control guard")
            return
        }
        guard case .define(.write(let result, let evaluatedTarget, _), let addition, let writes) = body,
              case .add = addition.operation,
              addition.children.count == 2,
              case .stateVariable(let source) = addition.children[0].operation,
              case .value(.integer(1)) = addition.children[1].operation else {
            Issue.record("The authored step no longer lowers to the proved checked-addition binding")
            return
        }
        guard case .and(let stepBody, let controlWrite) = writes,
              case .and(.guard_(let stepGuard), let countWrite) = stepBody,
              case .value(.boolean(true)) = stepGuard.operation,
              case .assign(let countTarget, let countValue) = countWrite,
              case .boundValue(let usedResult) = countValue.operation,
              case .assign(let controlTarget, let controlValue) = controlWrite,
              case .controlLocation(let next) = controlValue.operation else {
            Issue.record("The authored step no longer lowers to the proved complete-state updates")
            return
        }
        #expect(controlRead == pc.id && start == advance.id)
        #expect(source == count.id)
        #expect(evaluatedTarget == count.id && countTarget == count.id && usedResult == result)
        #expect(controlTarget == pc.id && next == done.id)
        #expect([controlGuard.children[0], controlGuard.children[1], addition.children[0],
                 addition.children[1], stepGuard, countValue, controlValue]
            .allSatisfy { $0.children.isEmpty })


        let rendered = try compiledFixture(CheckedExecutionOverflow.self, in: "NativeExecutionBoundaryTests.swift").render()
        let physicalModule = try ConfiguredInt64.checkingModuleComponents(rendered.tlaBundle.root.tla)
        _ = try #require(physicalModule.wire)
        let mathematicalModule = physicalModule.view
        #expect(Int.min == -Int.max - 1)
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)
        let direct = mathematicalModule.split(separator: "\n")
        let action = try #require(direct.first { $0.hasPrefix("advance ==") })
        let machine = try CheckedExecutionOverflow.Machine.makeMachine()
        #expect(try machine.formalCall(for: .advance) == FormalActionCall(name: "advance", arguments: []))
        let initial = try machine.formalProjection(of: machine.snapshot)
        let control = try #require(TLAStateProjection.Token(validating: "pc"))
        let countToken = try #require(TLAStateProjection.Token(validating: "count"))
        #expect(initial.entries.count == 2)
        #expect(initial.value(for: control) == .string("advance"))
        #expect(initial.value(for: countToken) == .int(Int.max))
        let failure = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowFailure0 ==") })
        let operands = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowOperands0 ==") })
        let operation = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowOperation0 ==") })
        let evaluation = try #require(direct.first { $0.hasPrefix("__SwiftTLAEvaluationOK ==") })
        #expect(operands == "__SwiftTLAOverflowOperands0 == <<count, 1>>")
        #expect(operation == "__SwiftTLAOverflowOperation0 == \"addition\"")
        #expect(direct.contains { $0.hasPrefix("__SwiftTLAAnyEvaluationFailure0 ==") })
        #expect(evaluation == "__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)")
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
        for checkDeadlock in [false, true] {
            let selected = try rendered.tlaBundle(checking: [], checkDeadlock: checkDeadlock)
            let cfg = try #require(selected.root.cfg)
            #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))
            #expect(cfg.contains("CHECK_DEADLOCK \(checkDeadlock ? "TRUE" : "FALSE")\n"))
        }

        let plusCal = try rendered.plusCalBundle().root.tla.split(separator: "\n")
        let binding = try #require(plusCal.firstIndex { $0.contains("with (__atomic_0 =") })
        #expect(binding > 0)
        if binding > 0 {
            let line = plusCal[binding - 1].trimmingCharacters(in: .whitespaces)
            let prefix = "when "
            let defined = try #require(line.hasPrefix(prefix) && line.hasSuffix(";")
                ? String(line.dropFirst(prefix.count).dropLast()) : nil)
            #expect(action.contains("IF \(defined) THEN"))
            #expect(action.contains("ELSE FALSE"))
            #expect(failure == "__SwiftTLAOverflowFailure0 == (((pc = \"advance\")) = TRUE /\\ ~(\(defined)))")
        }
        #expect(plusCal.contains(failure))
        #expect(plusCal.contains(operands))
        #expect(plusCal.contains(operation))
        #expect(plusCal.contains(evaluation))
    }

    @Test("generated subtraction preserves complete transitions and overflow failures")
    func subtractionPreservesGeneratedOutcomes() throws {
        let compiled = try syntaxSpecification(CheckedSubtractionOverflow.self, in: "NativeExecutionBoundaryTests.swift")
        let step = try #require(compiled.semantics.behavior.actions.first)
        guard case .and(.guard_(let control), let body) = step.body,
              case .equal = control.operation,
              case .define(_, let value, _) = body,
              case .subtract = value.operation,
              value.children.count == 2,
              case .stateVariable = value.children[0].operation,
              case .value(.integer(-1)) = value.children[1].operation else {
            Issue.record("The authored step no longer lowers to the checked subtraction rule")
            return
        }
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "CheckedSubtractionOverflow")))
        let swiftAction = try #require(try emitter.machineMembers().first {
            $0.description.contains("private static func _step0(")
        }?.description)
        let expectedSwift = try scalarArithmeticWitness(operation: "Subtract", operand: -1)
        let actualTokens = Array(Parser.parse(source: swiftAction).tokens(viewMode: .sourceAccurate)).map(\.text)
        let expectedTokens = Array(Parser.parse(source: expectedSwift).tokens(viewMode: .sourceAccurate)).map(\.text)
        #expect(actualTokens == expectedTokens)

        let initial = try CheckedSubtractionOverflow.Machine.initialMachines()
        #expect(Set(initial.map(\.state.count)) == [3, Int.max])
        var successful = try CheckedSubtractionOverflow.Machine.makeMachine(.init(count: 3))
        let transitionBefore = successful.state
        try successful.send(.advance)
        #expect(transitionBefore.count == 3 && successful.state.count == 4)
        let controlToken = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        let machine = try CheckedSubtractionOverflow.Machine.makeMachine(.init(count: Int.max))
        #expect(throws: NativeMachineEvaluationError.integerOverflow(
            .subtraction, operands: [Int.max, -1])) {
            try machine.successors(for: .advance)
        }

        let rendered = try compiledFixture(CheckedSubtractionOverflow.self, in: "NativeExecutionBoundaryTests.swift").render()
        expectConfiguredArithmetic(
            rendered, module: "CheckedSubtractionOverflow", operation: "subtraction", primitive: "Subtract",
            operand: #"<<"__SwiftTLA_UTF8_V1__INT64", -1, 65535, 65535, 65535>>"#
        )
        let plusCal = try rendered.plusCalBundle().root.tla.split(separator: "\n")
        let binding = try #require(plusCal.firstIndex { $0.contains("with (__atomic_0 =") })
        let guardLine = plusCal[binding - 1].trimmingCharacters(in: .whitespaces)
        let guard_ = try #require(guardLine.hasPrefix("when ") && guardLine.hasSuffix(";")
            ? String(guardLine.dropFirst(5).dropLast()) : nil)
        let small = "(count >= -1000000000 /\\ count <= 1000000000 /\\ -1 >= -1000000000 /\\ -1 <= 1000000000)"
        let exact = "(IF -1 > 0 THEN count >= \(TLAValue.int(.min).description) + (-1) ELSE IF -1 < 0 THEN count <= \(TLAValue.int(.max).description) + (-1) ELSE TRUE)"
        #expect(guard_ == "(IF \(small) THEN TRUE ELSE \(exact))")
        #expect(plusCal.contains("__SwiftTLAOverflowOperation0 == \"subtraction\""))
        #expect(plusCal.contains("__SwiftTLAOverflowOperands0 == <<count, -1>>"))

        let underflow = try CheckedSubtractionUnderflow.Machine.makeMachine()
        #expect(throws: NativeMachineEvaluationError.integerOverflow(
            .subtraction, operands: [Int.min + 1, 2])) {
            try underflow.successors(for: .advance)
        }
        let renderedUnderflow = try compiledFixture(CheckedSubtractionUnderflow.self, in: "NativeExecutionBoundaryTests.swift").render()
        expectConfiguredArithmetic(
            renderedUnderflow, module: "CheckedSubtractionUnderflow", operation: "subtraction", primitive: "Subtract",
            operand: #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>"#
        )
        let underflowPlusCal = try renderedUnderflow.plusCalBundle().root.tla
        #expect(underflowPlusCal.contains("IF 2 > 0 THEN count >= \(TLAValue.int(.min).description) + (2)"))
        #expect(underflowPlusCal.contains("__SwiftTLAOverflowOperands0 == <<count, 2>>"))
    }

    @Test("generated multiplication preserves complete transitions and overflow failures")
    func multiplicationPreservesGeneratedOutcomes() throws {
        let compiled = try syntaxSpecification(CheckedMultiplicationOverflow.self, in: "CheckedMultiplicationFixtures.swift")
        let step = try #require(compiled.semantics.behavior.actions.first)
        guard case .and(.guard_(let control), let body) = step.body,
              case .equal = control.operation,
              case .define(_, let value, _) = body,
              case .multiply = value.operation,
              value.children.count == 2,
              case .stateVariable = value.children[0].operation,
              case .value(.integer(2)) = value.children[1].operation else {
            Issue.record("The authored step no longer lowers to checked multiplication")
            return
        }

        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        var emitter = SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "CheckedMultiplicationOverflow")))
        let swiftAction = try #require(try emitter.machineMembers().first {
            $0.description.contains("private static func _step0(")
        }?.description)
        let expectedSwift = try scalarArithmeticWitness(operation: "Multiply", operand: 2)
        #expect(Array(Parser.parse(source: swiftAction).tokens(viewMode: .sourceAccurate)).map(\.text)
            == Array(Parser.parse(source: expectedSwift).tokens(viewMode: .sourceAccurate)).map(\.text))

        var successful = try CheckedMultiplicationOverflow.Machine.makeMachine(.init(count: 3))
        let transitionBefore = successful.state
        try successful.send(.advance)
        #expect(transitionBefore.count == 3 && successful.state.count == 6)
        let controlToken = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        for count in [Int.max, -Int.max] {
            let failing = try CheckedMultiplicationOverflow.Machine.makeMachine(.init(count: count))
            let before = failing.snapshot
            #expect(throws: NativeMachineEvaluationError.integerOverflow(
                .multiplication, operands: [count, 2])) {
                try failing.successors(for: .advance)
            }
            #expect(failing.snapshot == before)
        }

        let rendered = try compiledFixture(CheckedMultiplicationOverflow.self, in: "CheckedMultiplicationFixtures.swift").render()
        expectConfiguredArithmetic(
            rendered, module: "CheckedMultiplicationOverflow", operation: "multiplication", primitive: "Multiply",
            operand: #"<<"__SwiftTLA_UTF8_V1__INT64", 0, 0, 0, 2>>"#
        )
        let small = "(count >= -40000 /\\ count <= 40000 /\\ 2 >= -40000 /\\ 2 <= 40000)"
        let exact = "(count * 2 >= \(TLAValue.int(.min).description) /\\ count * 2 <= \(TLAValue.int(.max).description))"
        let guard_ = "(IF \(small) THEN TRUE ELSE \(exact))"
        let plusCal = try rendered.plusCalBundle().root.tla.split(separator: "\n")
        let binding = try #require(plusCal.firstIndex { $0.contains("with (__atomic_0 =") })
        #expect(plusCal[binding - 1].trimmingCharacters(in: .whitespaces) == "when \(guard_);")
        #expect(plusCal.contains("__SwiftTLAOverflowOperation0 == \"multiplication\""))
        #expect(plusCal.contains("__SwiftTLAOverflowOperands0 == <<count, 2>>"))
    }

    @Test("nested negation preserves ordered failure and complete state")
    func negationPreservesGeneratedOutcomes() throws {
        #expect(Int.min == -Int.max - 1)
        var successful = try CheckedNestedNegation.Machine.makeMachine(.init(count: 3))
        let transitionBefore = successful.state
        try successful.send(.advance)
        #expect(transitionBefore.count == 3 && successful.state.count == -2)
        let controlToken = try #require(TLAStateProjection.Token(validating: "pc"))
        #expect(try successful.formalProjection(of: successful.snapshot).value(for: controlToken) == .string("Done"))

        let failing = try CheckedNestedNegation.Machine.makeMachine(.init(count: -Int.max))
        let before = failing.snapshot
        #expect(throws: NativeMachineEvaluationError.integerOverflow(
            .negation, operands: [Int.min])) {
            try failing.successors(for: .advance)
        }
        #expect(failing.snapshot == before)

        let rendered = try compiledFixture(CheckedNestedNegation.self, in: "NativeExecutionBoundaryTests.swift").render()
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK", "TypeOK"]))
        let output = rendered.tlaBundle.root.tla
        #expect(output.contains("__SwiftTLAOverflowOperation0 == \"subtraction\""))
        #expect(output.contains("__SwiftTLAOverflowOperation0_1 == \"negation\""))
        #expect(output.contains("__SwiftTLAOverflowOperands0_1 == <<(count - 1)>>"))
        #expect(output.contains("IF ((count - 1) >= -1000000000 /\\ (count - 1) <= 1000000000) THEN TRUE ELSE (count - 1) # \(TLAValue.int(.min).description)"))
        #expect(output.contains("__SwiftTLAAnyEvaluationFailure0 =="))
        #expect(output.contains("__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)"))
    }

    @Test("generated TLA export rejects a different target Int width")
    func rejectsCrossWidthExport() throws {
        let source = TLAModuleSource(name: "WidthMismatch", extends: [], body: [])
        do {
            _ = try RenderedSpecification(_generatedModule: source,
                compilationIdentity: "width-mismatch", declarations: [], _generatedConstants: [], checkDeadlock: false,
                _generatedIntegerBitWidth: Int.bitWidth - 1, _generatedIntrinsicInvariants: [],
                invariants: [], reachabilityProperties: [], properties: [], refinements: [],
                symmetry: [], actions: [])
            Issue.record("Expected a target-width diagnostic")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .compilationIdentityMismatch)
            #expect(diagnostic.path == "generatedIntegerBitWidth")
        }
    }

    @Test("generated Swift retains valid Int results beyond TLC's integer range")
    func arithmeticAboveTLCIntegerRange() throws {
        var machine = try CheckedExecutionBeyondTLCIntegerRange.Machine.makeMachine()
        try machine.send(.advance)
        #expect(machine.state.count == 2_147_483_648)
    }

    @Test("evidence callback errors do not become model evaluation failures")
    func callbackErrorIsNotModelFailure() throws {
        let machine = try DuplicateExecutionPaths.Machine.makeMachine()
        let callbackError = NativeMachineEvaluationError.integerOverflow(.addition, operands: [1, 2])
        var modelFailureEvents = 0
        #expect(throws: callbackError) {
            _ = try MachineValidator.run(initialMachines: [machine], maximumStates: 3,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                if case .evaluationFailure = event { modelFailureEvents += 1 }
                if case .edge = event { throw callbackError }
            }
        }
        #expect(modelFailureEvents == 0)
    }

    @Test("invariant violations remain executable and observable")
    func invariantsAreObservations() throws {
        var machine = try ReachableInvariantFailure.Machine.makeMachine()
        #expect(try machine.violatedInvariants(atLevel: 1).isEmpty)
        try machine.send(.advance)
        #expect(machine.state.count == 1)
        #expect(try machine.violatedInvariants(atLevel: 2) == [.Zero])
    }
}

@TLAModel(.fixture)
private enum CheckedRecordConversion {

    enum Level: Int, CaseIterable, FiniteTLAValueDomain {
        case zero = 0
        static var defaultValue: Self { .zero }
        static let finiteValues = allCases
    }
    struct IntegerRecord: Hashable, Sendable { let count: Int }
    struct FiniteRecord: Hashable, Sendable { let count: Level }
    @_FixtureState struct State {
        var record: IntegerRecord
    }

    enum Action: String, CaseIterable, Sendable {
        case valid
        case change
        case invalid
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedRecordConversion") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                record: .value(IntegerRecord(count: 0)))
            Algorithm("checkedRecordConversion", label: "CheckedRecordConversion") {
                Do(
                    Action.valid,
                    when: state.record.expr.assuming(FiniteRecord.self).count == Level.zero
                ) {}
                Do(Action.change) {
                    Assign(state.record.count, to: 1)
                }
                Do(
                    Action.invalid,
                    when: state.record.expr.assuming(FiniteRecord.self).count == Level.zero
                ) {}
            }
        }
    }
}

extension NativeExecutionBoundaryTests {

    private func expectConfiguredArithmetic(
        _ rendered: RenderedSpecification, module: String, operation: String, primitive: String, operand: String
    ) {
        let lines = Set(rendered.tlaBundle.root.tla.components(separatedBy: "\n"))
        let arguments = "(count, \(operand))"
        let guard_ = "__\(module)_Int64Can\(primitive)\(arguments)"
        let result = "__\(module)_Int64\(primitive)\(arguments)"
        let entryGuard = #"((pc = "advance")) = TRUE"#
        let terminal = #"((TRUE /\ count' = __atomic_0) /\ pc' = "Done")"#
        let action = "advance == (\(entryGuard) /\\ (IF \(guard_) THEN (LET __atomic_0 == \(result) IN \(terminal)) ELSE FALSE))"
        #expect(lines.contains(action))
        #expect(lines.contains("__SwiftTLAOverflowFailure0 == (\(entryGuard) /\\ ~(\(guard_)))"))
        #expect(lines.contains("__SwiftTLAOverflowOperands0 == <<count, \(operand)>>"))
        #expect(lines.contains("__SwiftTLAOverflowOperation0 == \"\(operation)\""))
        #expect(lines.contains("__SwiftTLAAnyEvaluationFailure0 == (IF (pc = \"advance\") THEN ~(\(guard_)) ELSE FALSE)"))
        #expect(lines.contains("__SwiftTLAEvaluationOK == ~(__SwiftTLAAnyEvaluationFailure0)"))
        #expect(lines.contains("  /\\ __\(module)_Int64InRange(count)"))
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
    }

    private func scalarArithmeticWitness(operation: String, operand: Int) throws -> String {
        nativeWitnessSource("""
        @inline(__always)
        private static func _step0(_ _value_count_0: inout Int, _ _value_pc_1: inout _ControlLocation,
                                   checking context: inout CheckingContext<CheckingRegisters>?) throws -> Bool {
            @inline(__always) func evaluate(_ _value_count_0: Int, _ _value_pc_1: _ControlLocation) throws -> (Int, _ControlLocation)? {
                let _writeCheckpoint = SwiftTLA._nativeWriteHistoryCheckpoint(context)
                defer { SwiftTLA._nativeRewindWriteHistory(&context, to: _writeCheckpoint) }
                guard (SwiftTLA._nativeEqual(_value_pc_1, _ControlLocation.location0)) else { return nil }
                let ___atomic_0_0: Int
                do {
                    ___atomic_0_0 = (try { () throws -> Int in
                        let _arithmetic0: Int = _value_count_0
                        let _arithmetic1: Int = \(operand)
                        let _arithmetic2: Int = try SwiftTLA._nativeInt\(operation)(_arithmetic0, _arithmetic1)
                        return _arithmetic2
                    }())
                } catch let failure as NativeMachineEvaluationError where SwiftTLA._nativeIsModelEvaluationFailure(failure) {
                    SwiftTLA._nativeRecordReachedWriteFailure(&context, action: 0, branch: 0, site: 0, target: 0, reason: failure)
                    throw failure
                }
                SwiftTLA._nativeRecordReachedWrite(&context, binding: 0, target: 0, value: SwiftTLA._nativeFormalInt(___atomic_0_0))
                let _next0: Int = ___atomic_0_0
                let _next1: _ControlLocation = _ControlLocation.location1
                return (_next0, _next1)
            }
            guard case let (_next0, _next1)? = try evaluate(_value_count_0, _value_pc_1) else { return false }
            _value_count_0 = _next0
            _value_pc_1 = _next1
            return true
        }
        """)
    }

    @Test("record narrowing preserves valid fields and rejects out-of-domain values")
    func checkedRecordConversion() throws {
        var machine = try CheckedRecordConversion.Machine.makeMachine()
        try machine.send(.valid)
        try machine.send(.change)
        let before = machine.state
        #expect(before.record.count == 1)
        #expect(throws: NativeMachineEvaluationError.noMatchingCase) {
            try machine.send(.invalid)
        }
        #expect(machine.state == before)

        let rendered = try compiledFixture(CheckedRecordConversion.self, in: "NativeExecutionBoundaryTests.swift").render()
        #expect(rendered.intrinsicInvariantNames == ["TypeOK", "__SwiftTLAEvaluationOK"])
        let cfg = try #require(rendered.tlaBundle(checking: [], checkDeadlock: false).root.cfg)
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))

        let syntax = Parser.parse(source: try String(contentsOfFile: #filePath, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "CheckedRecordConversion" })
        var emitter = SwiftEmitter(model: try ModelSourceCompiler.parseAndVerify(declaration))
        let members = try emitter.machineMembers()
        _ = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_step2"
        })
    }
}
