import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAPlugin
@testable import SwiftTLANativeCompiler
import SwiftTLACompilerSupport
import SwiftTLAMacros
import UpstreamParity

@TLAModel
private enum CartesianInitialSelection {
    struct State {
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
            let cartesianInitialSelection = Algorithm(label: "CartesianInitialSelection") {
                Do(Action.advance) { Assign(state.left, to: state.left + state.right) }
            }
            cartesianInitialSelection
        }
    }
}

@TLAModel
private enum EmptyInitialSelection {
    struct State {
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
            let emptyInitialSelection = Algorithm(label: "EmptyInitialSelection") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            emptyInitialSelection
        }
    }
}

@TLAModel
private enum DuplicateExecutionPaths {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "DuplicateExecutionPaths") { state in
            let duplicateExecutionPaths = Algorithm(label: "DuplicateExecutionPaths") {
                Do(Action.advance) {
                    Either { Assign(state.count, to: 1) } or: { Assign(state.count, to: 1) }
                }
            }
            duplicateExecutionPaths
        }
    }
}

@TLAModel
private enum NestedChoiceExecution {
    struct State {
        var x: Int = 0
        var y: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case choose
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedChoiceExecution") { state in
            let nestedChoiceExecution = Algorithm(label: "NestedChoiceExecution") {
                Do(Action.choose, when: state.x == 0) {
                    Assign(state.x, to: 1)
                    Either {
                        Either { Assign(state.y, to: 2) } or: { Assign(state.y, to: 3) }
                    } or: {
                        Assign(state.y, to: 4)
                    }
                }
            }
            nestedChoiceExecution
        }
    }
}

@TLAModel
private enum HiddenControlAlternatives {
    struct State {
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
            let hiddenControlAlternatives = Algorithm(label: "HiddenControlAlternatives") {
                Do(Action.select) {
                    Either { Goto(Action.left) } or: { Goto(Action.right) }
                }
                Do(Action.left) { Assign(state.count, to: 1) }
                Do(Action.right) { Assign(state.count, to: 2) }
            }
            hiddenControlAlternatives
        }
    }
}

@TLAModel
private enum CheckedExecutionOverflow {
    struct State {
        var count: Int = 9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedExecutionOverflow") { state in
            let checkedExecutionOverflow = Algorithm(label: "CheckedExecutionOverflow") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            checkedExecutionOverflow
        }
    }
}

@TLAModel
private enum CheckedSubtractionOverflow {
    struct State {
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
            let algorithm = Algorithm(label: "CheckedSubtractionOverflow") {
                Do(Action.advance) { Assign(state.count, to: state.count - (-1)) }
            }
            algorithm
        }
    }
}

@TLAModel
private enum CheckedSubtractionUnderflow {
    struct State {
        var count: Int = -9_223_372_036_854_775_807
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedSubtractionUnderflow") { state in
            let algorithm = Algorithm(label: "CheckedSubtractionUnderflow") {
                Do(Action.advance) { Assign(state.count, to: state.count - 2) }
            }
            algorithm
        }
    }
}

@TLAModel
private enum CheckedNestedNegation {
    struct State {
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
            let algorithm = Algorithm(label: "CheckedNestedNegation") {
                Do(Action.advance) { Assign(state.count, to: -(state.count - 1)) }
            }
            algorithm
        }
    }
}

@TLAModel
private enum CheckedExecutionBeyondTLCIntegerRange {
    struct State {
        var count: Int = 2_147_483_647
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedExecutionBeyondTLCIntegerRange") { state in
            let algorithm = Algorithm(label: "CheckedExecutionBeyondTLCIntegerRange") {
                Do(Action.advance) { Assign(state.count, to: state.count + 1) }
            }
            algorithm
        }
    }
}

@TLAModel
private enum ReachableInvariantFailure {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "ReachableInvariantFailure") { state in
            let reachableInvariantFailure = Algorithm(label: "ReachableInvariantFailure") {
                Do(Action.advance) { Assign(state.count, to: 1) }
                Invariant("Zero") { state.count == 0 }
            }
            reachableInvariantFailure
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
        #expect(wrongPacket.packet == state.packet)
        #expect(wrongHistory.history == state.history)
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
        try checkDuplicateDeliveryBinding()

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

    private func checkDuplicateDeliveryBinding() throws {
        let compilation = try DuplicateExecutionPaths.spec.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(typeName: "DuplicateExecutionPaths", program: program))
        let members = try emitter.machineMembers()
        let wrapperIndex = try #require(members.firstIndex {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitSuccessors0"
        })
        let support = packageRoot().appendingPathComponent("Sources/SwiftTLA")
        let operations = try String(contentsOf: support.appendingPathComponent("NativeMachineOperations.swift"), encoding: .utf8)
        let checking = try String(contentsOf: support.appendingPathComponent("CheckingContext.swift"), encoding: .utf8)
        func binding(_ declarations: [DeclSyntax], contextSource: String) throws -> Data {
            try nativePublicSendBinding(declarations.map(\.description).joined(separator: "\n"),
                operations: operations, checking: contextSource,
                module: "SwiftTLADuplicateSendBinding", binding: "CatalogSendBinding")
        }

        let actual = try binding(members, contextSource: checking)
        Attachment.record(Array(actual), named: "DuplicateSendBinding.tla")
        let append = "branchYields?.append(contentsOf: yields)"
        try #require(checking.components(separatedBy: append).count == 2)
        let lostPrefix = checking.replacingOccurrences(of: append, with: "if branchYields != nil { branchYields = yields }")
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try binding(members, contextSource: lostPrefix)
        }
        let wrapper = members[wrapperIndex].description
        let stored = "emitted.append(candidate)"
        try #require(wrapper.components(separatedBy: stored).count == 2)
        let corrupted = wrapper.replacingOccurrences(of: stored, with: "emitted.append(state)")
        var amended = members
        amended[wrapperIndex] = try #require(Parser.parse(source: corrupted).statements.first?.item.as(DeclSyntax.self))
        #expect(throws: InitialFailureEvidenceError.unsupportedGeneratedOutput) {
            try binding(amended, contextSource: checking)
        }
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
        let compiled = try CheckedExecutionOverflow.spec.compile()
        let count = try #require(compiled.layout.variables.first { $0.declaration.name == "count" })
        let pc = try #require(compiled.layout.variables.first { $0.declaration.name == "pc" })
        let advance = try #require(compiled.layout.controlLocations.first { $0.renderedName == "advance" })
        let done = try #require(compiled.layout.controlLocations.first { $0.renderedName == "Done" })
        let actionLayout = try #require(compiled.layout.actions.first { $0.renderedName == "advance" })
        let termination = try #require(compiled.layout.actions.first { $0.isTermination })
        let compiledAction = try #require(compiled.semantics.behavior.actions.first)
        #expect(compiled.layout.variables.count == 2)
        #expect(compiled.layout.controlLocations.count == 2)
        #expect(compiled.layout.actions.count == 2)
        #expect(compiled.semantics.behavior.actions.count == 2)
        #expect(!actionLayout.isTermination)
        #expect(compiledAction.id == actionLayout.id)
        #expect(compiledAction.bindings.isEmpty)
        #expect(compiled.semantics.behavior.actions[1].id == termination.id)
        guard case .and(.guard_(let controlGuard), let body) = compiledAction.body,
              case .equal = controlGuard.operation, controlGuard.children.count == 2,
              case .stateVariable(let controlRead) = controlGuard.children[0].operation,
              case .controlLocation(let start) = controlGuard.children[1].operation else {
            Issue.record("The authored step no longer lowers to the proved control guard")
            return
        }
        guard case .define(let result, let addition, let writes) = body,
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
        #expect(countTarget == count.id && usedResult == result)
        #expect(controlTarget == pc.id && next == done.id)
        #expect([controlGuard.children[0], controlGuard.children[1], addition.children[0],
                 addition.children[1], stepGuard, countValue, controlValue]
            .allSatisfy { $0.children.isEmpty })

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let generatedAction = try #require(program.behavior.actions.first)
        let sourceAction = try #require(CheckedExecutionOverflow.spec.loweredSourceModel().actions.first)
        try StraightLineAssignmentCheck.verifyCompiled(sourceAction,
            bindings: generatedAction.bindings, body: generatedAction.body, layout: program.layout)
        guard case .and(.guard_(let compiledControlGuard), let compiledTail) = generatedAction.body,
              compiledControlGuard.children.count == 2 else {
            Issue.record("The compiled action lost its sequential control guard")
            return
        }
        let wrongControlGuard = CompiledExpression(operation: .equal,
            resultType: compiledControlGuard.resultType,
            children: [compiledControlGuard.children[0], .controlLocation(done.id)])
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineAssignmentCheck.verifyCompiled(sourceAction,
                bindings: generatedAction.bindings,
                body: .and(.guard_(wrongControlGuard), compiledTail), layout: program.layout)
        }
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "CheckedExecutionOverflow", program: program))
        let members = try emitter.machineMembers()
        let initialDeclaration = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_initialStates"
        })
        let countBinding = emitter.variable(count.id)
        let originalLiteral = "let \(countBinding): \(nativeIntType) = \(Int.max)"
        let wrongInitialSource = initialDeclaration.description.replacingOccurrences(
            of: originalLiteral, with: "let \(countBinding): \(nativeIntType) = 0")
        #expect(wrongInitialSource != initialDeclaration.description)
        let wrongInitial = try #require(Parser.parse(source: wrongInitialSource)
            .statements.first?.item.as(DeclSyntax.self))
        let initialBindings = program.behavior.initializations.map { initialization in
            "let \(emitter.variable(initialization.variable))"
        }
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedInitialBindings(wrongInitial, expected: initialBindings,
                expectedLoops: [:], expectedCandidateSources: [:],
                expectedIntLiterals: [countBinding: Int.max])
        }
        let failureVisitor = try #require(members.first { declaration in
            guard let function = declaration.as(FunctionDeclSyntax.self) else { return false }
            return function.name.text == "_visitSuccessors"
                && function.signature.parameterClause.parameters.last?.firstName.text == "onEvaluationFailure"
        })
        let lostFailure = failureVisitor.description.replacingOccurrences(
            of: "onEvaluationFailure(action, reason)",
            with: "onEvaluationFailure(action, .noSatisfyingChoice)")
        #expect(lostFailure != failureVisitor.description)
        let wrongFailureVisitor = try #require(Parser.parse(source: lostFailure)
            .statements.first?.item.as(DeclSyntax.self))
        let wrongMembers = members.map { $0.id == failureVisitor.id ? wrongFailureVisitor : $0 }
        let actions = emitter.model.api.actions
        #expect(actions.allSatisfy { $0.bindings.isEmpty })
        let routes = actions.map { api in
            (name: api.swiftIdentifier, id: api.compiledAction.ordinal,
             formalName: program.layout.actions[api.compiledAction.ordinal].renderedName)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedActionRoutingOutput(wrongMembers, routes: routes,
                allActions: routes.map { ($0.name, $0.id, $0.formalName, 0) },
                candidates: routes.map { ($0.name, []) }, configurationArguments: "")
        }
        let successor = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitSuccessors\(generatedAction.id.ordinal)"
        })
        try verifyGeneratedSuccessorOutput(successor, body: generatedAction.body, actionID: generatedAction.id.ordinal,
            parameters: "", arguments: "", configurationParameters: "", configurationArguments: "")
        let droppedUpdate = successor.description.replacingOccurrences(
            of: "updates.applying(to: state)", with: "state")
        #expect(droppedUpdate != successor.description)
        let wrongSuccessor = try #require(Parser.parse(source: droppedUpdate)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedSuccessorOutput(wrongSuccessor, body: generatedAction.body, actionID: generatedAction.id.ordinal,
                parameters: "", arguments: "", configurationParameters: "", configurationArguments: "")
        }
        let validationEntry = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "visitValidationOutcomes"
        })
        try verifyGeneratedValidationDelegationOutput(validationEntry)
        let droppedFailureHandler = validationEntry.description.replacingOccurrences(
            of: ", onEvaluationFailure: onEvaluationFailure", with: "")
        #expect(droppedFailureHandler != validationEntry.description)
        let wrongEntry = try #require(Parser.parse(source: droppedFailureHandler)
            .statements.first?.item.as(DeclSyntax.self))
        #expect(throws: CompilationDiagnostic.self) {
            try verifyGeneratedValidationDelegationOutput(wrongEntry)
        }
        let swiftAction = try #require(members.first {
            $0.description.contains("private static func _visitUpdates0(")
        }?.description)
        let swiftWitness = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/CheckedExecutionOverflowSwiftWitness.txt")
            .standardizedFileURL
        let expectedSwift = nativeWitnessSource(try String(contentsOf: swiftWitness, encoding: .utf8))
        let emittedTokens = Array(Parser.parse(source: swiftAction).tokens(viewMode: .sourceAccurate)).map(\.text)
        let witnessTokens = Array(Parser.parse(source: expectedSwift).tokens(viewMode: .sourceAccurate)).map(\.text)
        #expect(emittedTokens == witnessTokens)
        let emittedUpdate = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0"
        })
        let emittedWrites = try emitter.actionFunctions(generatedAction).writes
        try verifyGeneratedActionWriteOutput(emittedUpdate, action: generatedAction.body, emitter: emitter, parts: emittedWrites)
        let boundAddition = "SwiftTLA._nativeIntAdd"
        try #require(swiftAction.components(separatedBy: boundAddition).count == 2)
        for replacement in ["_nativeIntAdd", "SwiftTLA._NativeMachineOperations.add"] {
            let rebound = swiftAction.replacingOccurrences(of: boundAddition, with: replacement)
            try #require(rebound != swiftAction)
            let reboundUpdate = try #require(Parser.parse(source: rebound)
                .statements.first?.item.as(DeclSyntax.self))
            do {
                try verifyGeneratedActionWriteOutput(reboundUpdate, action: generatedAction.body, emitter: emitter, parts: emittedWrites)
                Issue.record("A generated addition can bind a caller's helper instead of the library")
            } catch let diagnostic as CompilationDiagnostic {
                #expect(diagnostic.path == "native.action.binding.1")
            }
        }
        let wrongOperation = swiftAction.replacingOccurrences(
            of: "_nativeIntAdd(_arithmetic0, _arithmetic1)",
            with: "_NativeMachineOperations.subtract(_arithmetic0, _arithmetic1)")
        #expect(wrongOperation != swiftAction)
        let wrongUpdate = try #require(Parser.parse(source: wrongOperation)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionWriteOutput(wrongUpdate, action: generatedAction.body, emitter: emitter, parts: emittedWrites)
            Issue.record("A generated addition called subtraction")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.binding.1")
        }
        let reversedOperands = swiftAction.replacingOccurrences(
            of: "_nativeIntAdd(_arithmetic0, _arithmetic1)",
            with: "_nativeIntAdd(_arithmetic1, _arithmetic0)")
        #expect(reversedOperands != swiftAction)
        let reversedUpdate = try #require(Parser.parse(source: reversedOperands)
            .statements.first?.item.as(DeclSyntax.self))
        do {
            try verifyGeneratedActionWriteOutput(reversedUpdate, action: generatedAction.body, emitter: emitter, parts: emittedWrites)
            Issue.record("A generated addition reversed the compiled operands")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "native.action.binding.1")
        }

        let rendered = try compiledFixture(CheckedExecutionOverflow.self, in: "NativeExecutionBoundaryTests.swift").render()
        let physicalModule = try ConfiguredInt64.checkingModuleComponents(rendered.tlaBundle.root.tla)
        _ = try #require(physicalModule.wire)
        let mathematicalModule = physicalModule.view
        let initialPredicates = ["count = \(TLAValue.int(Int.max).description)", "pc = \"advance\"",
            StraightLineRenderedActionCheck.initialIntStatePredicate(named: "count")]
        try verifyRenderedInitialConjunction(mathematicalModule, predicates: initialPredicates,
            expectedIntLiterals: ["count": Int.max], expectedControlLocations: ["pc": "advance"],
            expectedIntStateNames: ["count"], expectedPredicateCount: 3, requireCompleteSimpleInitials: true)
        let initialPredicate = "  /\\ count = \(TLAValue.int(Int.max).description)"
        let wrongInitialModule = mathematicalModule.replacingOccurrences(
            of: initialPredicate, with: "  /\\ count = 0")
        #expect(wrongInitialModule != mathematicalModule)
        #expect(throws: CompilationDiagnostic.self) {
            try verifyRenderedInitialConjunction(wrongInitialModule,
                predicates: initialPredicates.map { $0.hasPrefix("count = ") ? "count = 0" : $0 },
                expectedIntLiterals: ["count": Int.max], expectedIntStateNames: ["count"],
                expectedPredicateCount: 3)
        }
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/CheckedExecutionOverflow.tla")
            .standardizedFileURL
        // The proof fixtures predate authored State and put hidden control first.
        func proofInputInAuthoredOrder(_ url: URL, countTerm: String) throws -> String {
            try String(contentsOf: url, encoding: .utf8)
                .replacingOccurrences(of: "VARIABLES pc, count", with: "VARIABLES count, pc")
                .replacingOccurrences(of: "<<pc, count>>", with: "<<count, pc>>")
                .replacingOccurrences(of: "  /\\ pc = \"advance\"\n  /\\ count = \(countTerm)",
                    with: "  /\\ count = \(countTerm)\n  /\\ pc = \"advance\"")
        }
        #expect(mathematicalModule == (try proofInputInAuthoredOrder(proofInput,
            countTerm: TLAValue.int(Int.max).description)))
        let symbolicProofInput = proofInput.deletingLastPathComponent()
            .appendingPathComponent("CheckedExecutionOverflowSymbolic.tla")
        #expect(Int.min == -Int.max - 1)
        #expect(Int.min <= -2_000_000_000 && 2_000_000_000 <= Int.max)
        let symbolicOutput = mathematicalModule
            .replacingOccurrences(of: "MODULE CheckedExecutionOverflow ----",
                with: "MODULE CheckedExecutionOverflowSymbolic ----")
            .replacingOccurrences(of: "EXTENDS Integers, FiniteSets, Sequences\n\n\nVARIABLES",
                with: "EXTENDS Integers, FiniteSets, Sequences\n\nCONSTANTS SwiftIntMin, SwiftIntMax\n\nVARIABLES")
            .replacingOccurrences(of: TLAValue.int(.min).description, with: "SwiftIntMin")
            .replacingOccurrences(of: TLAValue.int(.max).description, with: "SwiftIntMax")
        #expect(symbolicOutput == (try proofInputInAuthoredOrder(symbolicProofInput, countTerm: "SwiftIntMax")))
        let direct = mathematicalModule.split(separator: "\n")
        let action = try #require(direct.first { $0.hasPrefix("advance ==") })
        let machine = try CheckedExecutionOverflow.Machine.makeMachine()
        #expect(try machine.formalCall(for: .advance) == FormalActionCall(name: "advance", arguments: []))
        let initial = try machine.formalProjection(of: machine.snapshot)
        #expect(try renderedInitialStates(in: compiled) == [initial])
        let control = try #require(TLAStateProjection.Token(validating: "pc"))
        let countToken = try #require(TLAStateProjection.Token(validating: "count"))
        #expect(initial.entries.count == 2)
        #expect(initial.value(for: control) == .string("advance"))
        #expect(initial.value(for: countToken) == .int(Int.max))
        let failure = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowFailure0 ==") })
        let operands = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowOperands0 ==") })
        let operation = try #require(direct.first { $0.hasPrefix("__SwiftTLAOverflowOperation0 ==") })
        let evaluation = try #require(direct.first { $0.hasPrefix("__SwiftTLAEvaluationOK ==") })
        let output = try program.renderModule()
        let checked = try ConfiguredInt64.checkingModuleComponents(output.renderedModuleSource)
        let failureDeclarations = try output.evaluationFailureDeclarations.map {
            try checked.wire?.checkingView($0) ?? $0
        }
        let renderedAction = try #require(direct.first { $0.hasPrefix("advance == ") })
            .dropFirst("advance == ".count)
        let missingFailure = checked.view.replacingOccurrences(
            of: "\(failure)\n", with: "")
        #expect(missingFailure != checked.view)
        #expect(throws: CompilationDiagnostic.self) {
            try StraightLineRenderedActionCheck.verifyDeclaration(generatedAction, named: "advance",
                body: String(renderedAction), module: missingFailure,
                layout: program.layout, binders: program.binderNames,
                failureDeclarations: failureDeclarations)
        }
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

    @Test("Nested arithmetic output retains its compiled operations and operand order")
    func nestedArithmeticOutputRetainsCompiledOperations() throws {
        let compiled = try GeneratedArithmeticFailureOrderModel.spec.compile()
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        let action = try #require(program.behavior.actions.first)
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "GeneratedArithmeticFailureOrderModel", program: program))
        let members = try emitter.machineMembers()
        let visitor = try #require(members.first {
            $0.description.contains("private static func _visitUpdates0(")
        }?.description)
        let writes = try emitter.actionFunctions(action).writes
        func check(_ source: String) throws {
            let declaration = try #require(Parser.parse(source: source)
                .statements.first?.item.as(DeclSyntax.self))
            try verifyGeneratedActionWriteOutput(declaration, action: action.body, emitter: emitter, parts: writes)
        }
        try check(visitor)
        let wrongOperation = visitor.replacingOccurrences(
            of: "_NativeMachineOperations.divide(_arithmetic", with: "_nativeIntAdd(_arithmetic")
        #expect(wrongOperation != visitor)
        #expect(throws: CompilationDiagnostic.self) { try check(wrongOperation) }
        let reversedOperands = visitor.replacingOccurrences(
            of: "_nativeIntAdd(_arithmetic3, _arithmetic4)",
            with: "_nativeIntAdd(_arithmetic4, _arithmetic3)")
        #expect(reversedOperands != visitor)
        #expect(throws: CompilationDiagnostic.self) { try check(reversedOperands) }
    }

    @Test("generated subtraction preserves complete transitions and overflow failures")
    func subtractionPreservesGeneratedOutcomes() throws {
        let compiled = try CheckedSubtractionOverflow.spec.compile()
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
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "CheckedSubtractionOverflow", program: program))
        let swiftAction = try #require(try emitter.machineMembers().first {
            $0.description.contains("private static func _visitUpdates0(")
        }?.description)
        let expectedSwift = try scalarArithmeticWitness(operation: "subtract", operand: -1)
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
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
        let output = rendered.tlaBundle.root.tla
        #expect(output.contains("__SwiftTLAOverflowOperation0 == \"subtraction\""))
        #expect(output.contains("__SwiftTLAOverflowOperands0 == <<count, -1>>"))
        let plusCal = try rendered.plusCalBundle().root.tla.split(separator: "\n")
        let binding = try #require(plusCal.firstIndex { $0.contains("with (__atomic_0 =") })
        let guardLine = plusCal[binding - 1].trimmingCharacters(in: .whitespaces)
        let guard_ = try #require(guardLine.hasPrefix("when ") && guardLine.hasSuffix(";")
            ? String(guardLine.dropFirst(5).dropLast()) : nil)
        let small = "(count >= -1000000000 /\\ count <= 1000000000 /\\ -1 >= -1000000000 /\\ -1 <= 1000000000)"
        let exact = "(IF -1 > 0 THEN count >= \(TLAValue.int(.min).description) + (-1) ELSE IF -1 < 0 THEN count <= \(TLAValue.int(.max).description) + (-1) ELSE TRUE)"
        #expect(guard_ == "(IF \(small) THEN TRUE ELSE \(exact))")
        #expect(output.contains("IF \(guard_) THEN"))
        #expect(output.contains("__SwiftTLAOverflowFailure0 == (((pc = \"advance\")) = TRUE /\\ ~(\(guard_)))"))
        #expect(plusCal.contains("__SwiftTLAOverflowOperation0 == \"subtraction\""))
        #expect(plusCal.contains("__SwiftTLAOverflowOperands0 == <<count, -1>>"))

        let underflow = try CheckedSubtractionUnderflow.Machine.makeMachine()
        #expect(throws: NativeMachineEvaluationError.integerOverflow(
            .subtraction, operands: [Int.min + 1, 2])) {
            try underflow.successors(for: .advance)
        }
        let underflowTLA = try compiledFixture(CheckedSubtractionUnderflow.self, in: "NativeExecutionBoundaryTests.swift").render().tlaBundle.root.tla
        #expect(underflowTLA.contains("IF 2 > 0 THEN count >= \(TLAValue.int(.min).description) + (2)"))
        #expect(underflowTLA.contains("__SwiftTLAOverflowOperation0 == \"subtraction\""))
        #expect(underflowTLA.contains("__SwiftTLAOverflowOperands0 == <<count, 2>>"))
    }

    @Test("generated multiplication preserves complete transitions and overflow failures")
    func multiplicationPreservesGeneratedOutcomes() throws {
        let compiled = try CheckedMultiplicationOverflow.spec.compile()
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

        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compiled))
        var emitter = NativeSwiftEmitter(model: try MacroCompilation(
            typeName: "CheckedMultiplicationOverflow", program: program))
        let swiftAction = try #require(try emitter.machineMembers().first {
            $0.description.contains("private static func _visitUpdates0(")
        }?.description)
        let expectedSwift = try scalarArithmeticWitness(operation: "multiply", operand: 2)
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
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
        let output = rendered.tlaBundle.root.tla
        let small = "(count >= -40000 /\\ count <= 40000 /\\ 2 >= -40000 /\\ 2 <= 40000)"
        let exact = "(count * 2 >= \(TLAValue.int(.min).description) /\\ count * 2 <= \(TLAValue.int(.max).description))"
        let guard_ = "(IF \(small) THEN TRUE ELSE \(exact))"
        #expect(output.contains("IF \(guard_) THEN"))
        #expect(output.contains("__SwiftTLAOverflowFailure0 == (((pc = \"advance\")) = TRUE /\\ ~(\(guard_)))"))
        #expect(output.contains("__SwiftTLAOverflowOperation0 == \"multiplication\""))
        #expect(output.contains("__SwiftTLAOverflowOperands0 == <<count, 2>>"))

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
        #expect(rendered.intrinsicInvariantNames == Set(["__SwiftTLAEvaluationOK"]))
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
        let source = "---- MODULE WidthMismatch ----\n====\n"
        do {
            _ = try RenderedSpecification(_generatedModule: "WidthMismatch", source: source,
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


@TLAModel
private enum CheckedRecordConversion {

    enum Level: Int, CaseIterable, FiniteTLAValueDomain {
        case zero = 0
        static var defaultValue: Self { .zero }
        static let finiteValues = allCases
        var tlaValue: TLAValue { .int(rawValue) }
    }
    struct IntegerRecord: Hashable, Sendable { let count: Int }
    struct FiniteRecord: Hashable, Sendable { let count: Level }
    struct State {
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
            let checkedRecordConversion = Algorithm(label: "CheckedRecordConversion") {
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
            checkedRecordConversion
        }
    }
}

extension NativeExecutionBoundaryTests {

    private func scalarArithmeticWitness(operation: String, operand: Int) throws -> String {
        nativeWitnessSource("""
        private static func _visitUpdates0(from state: Snapshot, checking context: inout CheckingContext<CheckingRegisters>?,
            _ _emit: (_Updates) throws -> Void) throws -> [NativeMachineEvaluationError] {
            var updates = _Updates()
            do {
                guard (state._value_pc_1 == _ControlLocation.location0) else { return [] }
                let ___atomic_0_0 = (try { () throws -> Int in
                    let _arithmetic0: Int = state.state.count
                    let _arithmetic1: Int = \(operand)
                    let _arithmetic2: Int = try SwiftTLA._NativeMachineOperations.\(operation)(_arithmetic0, _arithmetic1)
                    return _arithmetic2
                }())
                updates._value_count_0 = ___atomic_0_0
                updates._value_pc_1 = _ControlLocation.location1
            } catch let failure as NativeMachineEvaluationError where failure.isModelEvaluationFailure {
                return [failure]
            }
            try _emit(updates)
            return []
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
        #expect(rendered.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        let proofInput = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/CheckedRecordConversion.tla")
            .standardizedFileURL
        let emitted = rendered.tlaBundle.root.tla
        let checked = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(emitted == checked)
        let cfg = try #require(rendered.tlaBundle(checking: [], checkDeadlock: false).root.cfg)
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))

        let syntax = Parser.parse(source: try String(contentsOfFile: #filePath, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "CheckedRecordConversion" })
        var emitter = NativeSwiftEmitter(model: try TLASpecVerifier.parseAndVerify(declaration))
        let members = try emitter.machineMembers()
        let visitor = try #require(members.first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates2"
        })
        let functions = members.compactMap { $0.as(FunctionDeclSyntax.self) }
        func referencedHelper(_ prefix: String) throws -> FunctionDeclSyntax {
            let names = Set(visitor.tokens(viewMode: .sourceAccurate).map(\.text).filter { $0.hasPrefix(prefix) })
            try #require(names.count == 1)
            return try #require(functions.first { names.contains($0.name.text) })
        }
        let rank = try referencedHelper("_nativeValueRank")
        let conversion = try referencedHelper("_nativeConvert")
        let emittedSwift = [visitor.description, rank.description, conversion.description].joined(separator: "\n")
        let swiftInput = proofInput.deletingLastPathComponent()
            .appendingPathComponent("CheckedRecordConversionSwiftVisitor.txt")
        let expectedSwift = nativeWitnessSource(try String(contentsOf: swiftInput, encoding: .utf8))
            .replacingOccurrences(of: "__PROOF_RANK__", with: rank.name.text)
            .replacingOccurrences(of: "__PROOF_CONVERT__", with: conversion.name.text)
        func tokens(_ source: String) -> [String] {
            Parser.parse(source: source).tokens(viewMode: .sourceAccurate).map(\.text)
        }
        #expect(tokens(emittedSwift) == tokens(expectedSwift))
        let acceptedCase = "case 0: return Level.`zero`"
        try #require(conversion.description.components(separatedBy: acceptedCase).count == 2)
        let wrongCase = emittedSwift.replacingOccurrences(of: acceptedCase, with: "case 1: return Level.`zero`")
        try #require(wrongCase != emittedSwift)
        #expect(tokens(wrongCase) != tokens(expectedSwift))
    }
}
