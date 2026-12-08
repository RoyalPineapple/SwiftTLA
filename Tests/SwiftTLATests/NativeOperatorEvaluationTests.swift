import SwiftTLACompilerSupport
import Foundation
import SwiftParser
import SwiftSyntax
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

// Explicit formal fixtures test call-by-name at the native compiler boundary.
@TLAModel
private enum RecursiveCallbackCapture {
    static var spec: TLASpec {
        #spec("RecursiveCallbackCapture") {
            let result = Var<Int>("result")
            Variable(result, 0)
            FormalDefinition("Walk", parameters: [.operator("operation", arity: 1), .value("remaining")],
                body: StateExpr.if(StateExpr.variable("remaining") == 0,
                    then: StateExpr.operatorApplication(.reference("operation", arity: 1), [.value(0)]),
                    else: StateExpr.operatorApplication(.reference("Walk", arity: 2), [
                        .operator(.lambda(FormalLambda(parameters: ["ignored"], body: StateExpr.variable("remaining")))),
                        .value(StateExpr.variable("remaining") - 1)
                    ])))
            SwiftTLA.Action("walk") {
                result.becomes(Expr<Int>(StateExpr.operatorApplication(.reference("Walk", arity: 2), [
                    .operator(.lambda(FormalLambda(parameters: ["ignored"], body: 99))), .value(2)
                ])))
            }
        }
    }
}

@TLAModel
private enum BoundedOperatorExecution {
    static var spec: TLASpec {
        #spec("BoundedOperatorExecution") {
            let result = Var<Int>("result")
            Variable(result, 0)
            SwiftTLA.Action("accepted") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("OnlyZero", parameters: ["value"],
                        domain: StateExpr.integerRange(0, 0), body: 7)
                ], StateExpr.variable("OnlyZero").applying(0))))
            }
            SwiftTLA.Action("rejected") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("OnlyZero", parameters: ["value"],
                        domain: StateExpr.integerRange(0, 0), body: 7)
                ], StateExpr.variable("OnlyZero").applying(1))))
            }
            SwiftTLA.Action("domainFailure") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("Bounded", parameters: ["value"],
                        domain: StateExpr.integerRange(StateExpr.variable("result") / 0, 0), body: 7)
                ], StateExpr.variable("Bounded").applying(
                    StateExpr.choose(StateExpr.integerRange(1, 0), "item", true)
                ))))
            }
            SwiftTLA.Action("argumentFailure") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("OnlyZero", parameters: ["value"],
                        domain: StateExpr.integerRange(0, 0), body: 7)
                ], StateExpr.variable("OnlyZero").applying(
                    StateExpr.choose(StateExpr.integerRange(1, 0), "item", true)
                ))))
            }
            SwiftTLA.Action("bodyFailure") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("OnlyZero", parameters: ["value"],
                        domain: StateExpr.integerRange(0, 0), body: StateExpr.variable("result") / 0)
                ], StateExpr.variable("OnlyZero").applying(0))))
            }
        }
    }
}

@TLAModel
private enum UnusedOperatorArguments {
    static var spec: TLASpec {
        #spec("UnusedOperatorArguments") {
            let result = Var<Int>("result")
            Variable(result, 0)
            FormalDefinition("Ignore", parameters: [.value("unused")], body: 7)
            FormalDefinition("Every", parameters: [.value("domain"), .value("unused")], body: StateExpr.forAll(
                StateExpr.variable("domain"), "item",
                StateExpr.variable("item") == StateExpr.variable("unused")
            ))
            FormalDefinition("Map", parameters: [.value("domain"), .value("unused")], body: StateExpr.setMap(
                StateExpr.variable("unused"), "item", StateExpr.variable("domain")
            ))
            SwiftTLA.Action("formal") {
                result.becomes(FormalCall("Ignore", Expr<Int>(1) / 0))
            }
            SwiftTLA.Action("local") {
                result.becomes(Expr<Int>(StateExpr.letIn([
                    LocalOperator("IgnoreLocal", parameters: ["unused"], body: 9)
                ], StateExpr.operatorApplication(
                    .reference("IgnoreLocal", arity: 1), [.value(StateExpr.variable("result") / 0)]
                ))))
            }
            SwiftTLA.Action("emptyDomain") {
                result.becomes(Expr<Int>(StateExpr.if(
                    StateExpr.operatorApplication(.reference("Every", arity: 2), [
                        .value(StateExpr.integerRange(1, 0)),
                        .value(StateExpr.variable("result") / 0)
                    ]),
                    then: 7,
                    else: 9
                )))
            }
            SwiftTLA.Action("emptyMapping") {
                result.becomes(Expr<Int>(StateExpr.operatorApplication(
                    .reference("Map", arity: 2), [
                        .value(StateExpr.integerRange(1, 0)),
                        .value(StateExpr.variable("result") / 0)
                    ]
                ).cardinality))
            }
        }
    }
}

@TLAModel
private enum ExhaustedOperatorDepth {
    static var spec: TLASpec {
        #spec("ExhaustedOperatorDepth") {
            let result = Var<Int>("result")
            Variable(result, 0)
            FormalDefinition("Loop", parameters: [], body: StateExpr.operatorApplication(.reference("Loop", arity: 0), []))
            SwiftTLA.Action("loop") {
                result.becomes(FormalCall("Loop"))
            }
        }
    }
}

@TLAModel
private enum NestedLambdaCallDepth {
    static var spec: TLASpec {
        #spec("NestedLambdaCallDepth") {
            let result = Var<Int>("result")
            Variable(result, 9)
            FormalDefinition("CountDown", parameters: [.value("remaining")], body: StateExpr.if(
                StateExpr.variable("remaining") == 0,
                then: 0,
                else: StateExpr.operatorApplication(
                    .lambda(FormalLambda(parameters: ["next"], body: StateExpr.operatorApplication(
                        .reference("CountDown", arity: 1), [.value(StateExpr.variable("next"))]
                    ))),
                    [.value(StateExpr.variable("remaining") - 1)]
                )
            ))
            SwiftTLA.Action("countDown") {
                result.becomes(FormalCall("CountDown", 2050))
            }
            SwiftTLA.Action("complete") {
                result.becomes(FormalCall("CountDown", 1000))
            }
        }
    }
}

@TLAModel
private enum TailArgumentFailureOrder {
    static var spec: TLASpec {
        #spec("TailArgumentFailureOrder") {
            let result = Var<Int>("result")
            Variable(result, 9)
            FormalDefinition("CountDown", parameters: [.value("remaining")], body: StateExpr.if(
                StateExpr.variable("remaining") == 0,
                then: 0,
                else: StateExpr.operatorApplication(.reference("CountDown", arity: 1), [.value(
                    StateExpr.if(
                        StateExpr.variable("remaining") == 1,
                        then: StateExpr.variable("remaining") / 0,
                        else: StateExpr.variable("remaining") - 1
                    )
                )])
            ))
            SwiftTLA.Action("atLimit") {
                result.becomes(FormalCall("CountDown", 4096))
            }
            SwiftTLA.Action("belowLimit") {
                result.becomes(FormalCall("CountDown", 4095))
            }
            FormalDefinition("FailBeforeRead", parameters: [.value("remaining")], body: StateExpr.if(
                StateExpr.variable("result") / 0 == StateExpr.variable("remaining"),
                then: 0,
                else: StateExpr.operatorApplication(.reference("FailBeforeRead", arity: 1), [.value(
                    StateExpr.variable("remaining")
                )])
            ))
            SwiftTLA.Action("earlyFailure") {
                result.becomes(FormalCall("FailBeforeRead", Expr<Int>(9_223_372_036_854_775_807) + 1))
            }
            FormalDefinition("Reverse", parameters: [.value("first"), .value("second")], body:
                StateExpr.variable("second") - StateExpr.variable("first")
            )
            SwiftTLA.Action("reverseFailure") {
                result.becomes(FormalCall("Reverse",
                    Expr<Int>(9_223_372_036_854_775_807) + 1,
                    Expr<Int>(1) / 0
                ))
            }
        }
    }
}

@TLAModel
private enum EvaluatedArgumentReuse {
    static var spec: TLASpec {
        #spec("EvaluatedArgumentReuse") {
            let result = Var<Int>("result")
            Variable(result, 9)
            FormalDefinition("Start", parameters: [.value("remaining")], body: StateExpr.if(
                StateExpr.variable("remaining") == 0,
                then: 0,
                else: StateExpr.operatorApplication(.reference("Finish", arity: 1), [.value(
                    StateExpr.operatorApplication(.reference("DeepValue", arity: 1), [.value(4093)])
                )])
            ))
            FormalDefinition("Finish", parameters: [.value("value")], body: StateExpr.if(
                StateExpr.variable("value") > 0,
                then: StateExpr.operatorApplication(.reference("Start", arity: 1), [.value(
                    StateExpr.variable("value") - 1
                )]),
                else: 0
            ))
            FormalDefinition("DeepValue", parameters: [.value("remaining")], body: StateExpr.if(
                StateExpr.variable("remaining") == 0,
                then: 1,
                else: StateExpr.operatorApplication(.reference("DeepValue", arity: 1), [.value(
                    StateExpr.variable("remaining") - 1
                )])
            ))
            SwiftTLA.Action("finish") {
                result.becomes(FormalCall("Start", 1))
            }
            FormalDefinition("UseTwice", parameters: [.value("value")], body: StateExpr.if(
                StateExpr.variable("value") > 0,
                then: StateExpr.operatorApplication(.reference("ReadLater", arity: 1), [.value(
                    StateExpr.variable("value")
                )]),
                else: 0
            ))
            FormalDefinition("ReadLater", parameters: [.value("value")], body: StateExpr.variable("value") - 1)
            SwiftTLA.Action("reuseOrdinary") {
                result.becomes(FormalCall("UseTwice", Expr<Int>(StateExpr.operatorApplication(
                    .reference("DeepValue", arity: 1), [.value(4094)]
                ))))
            }
            SwiftTLA.Action("reuseLet") {
                result.becomes(Expr<Int>(StateExpr.letValue(
                    "once",
                    StateExpr.operatorApplication(.reference("DeepValue", arity: 1), [.value(4095)]),
                    StateExpr.if(
                        StateExpr.variable("once") > 0,
                        then: StateExpr.operatorApplication(.reference("ReadLater", arity: 1), [.value(
                            StateExpr.variable("once")
                        )]),
                        else: 0
                    )
                )))
            }
        }
    }
}

// Division reads the denominator first; argument forcing must preserve that order.
@TLAModel
private enum DivisionArgumentOrder {
    static var spec: TLASpec {
        #spec("DivisionArgumentOrder") {
            let result = Var<Int>("result")
            Variable(result, 0)
            FormalDefinition("Divide", parameters: [.value("left"), .value("right")],
                body: StateExpr.variable("left") / StateExpr.variable("right"))
            SwiftTLA.Action("divide") {
                result.becomes(FormalCall("Divide", Expr<Int>(9_223_372_036_854_775_807) + 1, Expr<Int>(1) / 0))
            }
        }
    }
}

@TLAModel
private enum FunctionArgumentOrder {
    static var spec: TLASpec {
        #spec("FunctionArgumentOrder") {
            let result = Var<Int>("result")
            Variable(result, 0)
            FormalDefinition("Read", parameters: [.value("function"), .value("key")],
                body: StateExpr.variable("function").applying(StateExpr.variable("key")))
            SwiftTLA.Action("read") {
                result.becomes(FormalCall(as: Int.self, "Read",
                    If(Expr<Int>(1) / 0 == 0,
                        then: TupleExpr<Int>.literal(1),
                        else: TupleExpr<Int>.literal(2)),
                    Expr<Int>(9_223_372_036_854_775_807) + 1))
            }
        }
    }
}

@TLAModel
private enum MissingFunctionKey {
    struct State {
        var table: [Int: Int]
        var key: Int = 1
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case read
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "MissingFunctionKey") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                table: .value([0: 42]))

            Do(Action.read) { Assign(state.result, to: state.table[state.key]) }
        }
    }
}

@Suite struct NativeOperatorEvaluationTests {
    @Test("Recursive callbacks retain the previous call's parameter value")
    func recursiveCallbackKeepsLexicalCapture() throws {
        let compilation = try syntaxSpecification(RecursiveCallbackCapture.self, in: "NativeOperatorEvaluationTests.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        let action = try #require(compilation.layout.testActionID(named: "walk"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        for runtime in [CompiledRuntime(compilation: compilation), CompiledRuntime(program: program)] {
            let initial = try #require(try runtime.initialStates().first)
            let successor = try #require(try runtime.successors(for: action, from: initial).first)
            #expect(try successor.state.value(for: result) == .integer(1))
        }
        var machine = try RecursiveCallbackCapture.Machine.makeMachine()
        try machine.send(.walk)
        #expect(machine.state.result == 1)
    }

    @Test("function application evaluates a failing key before its function")
    func functionKeyFailsFirst() throws {
        let compilation = try syntaxSpecification(FunctionArgumentOrder.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "read"))
        #expect(throws: EvalError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try runtime.successors(for: action, from: initial)
        }
        var machine = try FunctionArgumentOrder.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.integerOverflow(.addition, operands: [Int.max, 1])) {
            try machine.send(.read)
        }
        #expect(machine.state == before)
    }

    @Test("a generated function read outside its domain fails without changing state")
    func missingFunctionKeyFails() throws {
        var machine = try MissingFunctionKey.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.functionArgumentOutsideDomain) {
            try machine.send(.read)
        }
        #expect(machine.state == before)

        let rendered = try compiledFixture(MissingFunctionKey.self, in: "NativeOperatorEvaluationTests.swift").render()
        #expect(rendered.intrinsicInvariantNames.contains("__SwiftTLAEvaluationOK"))
        let declarations = rendered.tlaBundle.root.tla.split(separator: "\n")
        let failure = try #require(declarations.first {
            $0.hasPrefix("__SwiftTLAFunctionArgumentOutsideDomainFailure0 ==")
        })
        #expect(failure.contains("key \\in DOMAIN (table)"))
        let proofInput = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("../../Verification/Semantics/MissingFunctionKey.tla")
            .standardizedFileURL
        let actual = rendered.tlaBundle.root.tla.replacingOccurrences(
            of: "__binder_SpecParser_[0-9]+_[0-9]+_", with: "__binder_",
            options: .regularExpression)
        let expectedProofModule = try String(contentsOf: proofInput, encoding: .utf8)
        #expect(actual == expectedProofModule)

        let source = Parser.parse(source: try String(contentsOfFile: #filePath, encoding: .utf8))
        let declaration = try #require(source.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "MissingFunctionKey" })
        var emitter = NativeSwiftEmitter(model: try TLASpecVerifier.parseAndVerify(declaration))
        let visitor = try #require(try emitter.machineMembers().first {
            $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0"
        })
        let swiftProofInput = proofInput.deletingLastPathComponent()
            .appendingPathComponent("MissingFunctionKeySwiftVisitor.txt")
        let expectedVisitor = nativeWitnessSource(try String(contentsOf: swiftProofInput, encoding: .utf8))
        func tokens(_ source: String) -> [String] {
            Parser.parse(source: source).tokens(viewMode: .sourceAccurate).map(\.text)
        }
        #expect(tokens(visitor.description) == tokens(expectedVisitor))
    }

    @Test("division evaluates the denominator argument before a failing numerator")
    func denominatorArgumentFailsFirst() throws {
        let compilation = try syntaxSpecification(DivisionArgumentOrder.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "divide"))
        #expect(throws: EvalError.divisionByZero) {
            try runtime.successors(for: action, from: initial)
        }
        var machine = try DivisionArgumentOrder.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.divide)
        }
        #expect(machine.state == before)
    }

    @Test("an empty mapping domain leaves its body argument unevaluated")
    func emptyMappingDoesNotForceBodyArguments() throws {
        let compilation = try syntaxSpecification(UnusedOperatorArguments.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "emptyMapping"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try UnusedOperatorArguments.Machine.makeMachine()
        #expect(try successor.state.value(for: result) == .integer(0))
        try machine.send(.emptyMapping)
        #expect(machine.state.result == 0)
    }

    @Test("an empty quantifier domain leaves its body argument unevaluated")
    func emptyDomainDoesNotForceBodyArguments() throws {
        let compilation = try syntaxSpecification(UnusedOperatorArguments.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "emptyDomain"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try UnusedOperatorArguments.Machine.makeMachine()
        #expect(try successor.state.value(for: result) == .integer(7))
        try machine.send(.emptyDomain)
        #expect(machine.state.result == 7)
    }

    @Test("formal and local operators do not evaluate unused invalid arguments")
    func unusedArgumentsRemainLazy() throws {
        let compilation = try syntaxSpecification(UnusedOperatorArguments.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        var formalMachine = try UnusedOperatorArguments.Machine.makeMachine()
        var localMachine = try UnusedOperatorArguments.Machine.makeMachine()
        let formalAction = try #require(compilation.layout.testActionID(named: "formal"))
        let localAction = try #require(compilation.layout.testActionID(named: "local"))
        let formalSuccessor = try #require(try runtime.successors(for: formalAction, from: initial).first)
        let localSuccessor = try #require(try runtime.successors(for: localAction, from: initial).first)
        try formalMachine.send(.formal)
        #expect(formalMachine.state.result == 7)
        try localMachine.send(.local)
        #expect(localMachine.state.result == 9)
        #expect(try formalSuccessor.state.value(for: result) == .integer(formalMachine.state.result))
        #expect(try localSuccessor.state.value(for: result) == .integer(localMachine.state.result))
    }

    @Test("native recursion stops at the shared formal limit without committing state")
    func recursionLimitIsTransactional() throws {
        let compilation = try syntaxSpecification(ExhaustedOperatorDepth.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "loop"))
        let limit = _NativeMachineOperations.maximumRecursiveDepth
        #expect(throws: EvalError.recursionDepthExceeded(limit)) {
            try runtime.successors(for: action, from: initial)
        }
        var machine = try ExhaustedOperatorDepth.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(limit)) {
            try machine.send(.loop)
        }
        #expect(machine.state == before)
        var modelFailures = 0
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(limit)) {
            try MachineValidator.run(initialMachines: [machine], maximumStates: 1,
                checking: .init(properties: [], checkDeadlock: false), stopOnViolation: false) { event in
                if case .evaluationFailure = event { modelFailures += 1 }
            }
        }
        #expect(modelFailures == 0)
        #expect(machine.state == before)
    }

    @Test("Lambda applications consume the same recursion budget as named calls")
    func lambdaFramesCountTowardLimit() throws {
        let compilation = try syntaxSpecification(NestedLambdaCallDepth.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "countDown"))
        let limit = _NativeMachineOperations.maximumRecursiveDepth
        // 2,050 named calls fit; the interleaved lambda calls exceed the limit.
        #expect(2050 < limit && 2050 * 2 > limit)
        #expect(throws: EvalError.recursionDepthExceeded(limit)) {
            try _visitNativeInitialBranch {
                _ = try runtime.successors(for: action, from: initial)
            } onEvaluationFailure: { _ in
                Issue.record("A compiled call-depth limit became a completed model failure")
            }
        }
        var machine = try NestedLambdaCallDepth.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(limit)) {
            try _visitNativeInitialBranch {
                try machine.send(.countDown)
            } onEvaluationFailure: { _ in
                Issue.record("A native call-depth limit became a completed model failure")
            }
        }
        #expect(machine.state == before)
    }

    @Test("deep calls through lambdas return the same value as formal execution")
    func deepLambdaCallsComplete() throws {
        let compilation = try syntaxSpecification(NestedLambdaCallDepth.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "complete"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try NestedLambdaCallDepth.Machine.makeMachine()
        try machine.send(.complete)
        #expect(machine.state.result == 0)
        #expect(try successor.state.value(for: result) == .integer(machine.state.result))
    }

    @Test("the call budget is checked before evaluating a deferred tail argument")
    func tailArgumentsPreserveFailureOrder() throws {
        let compilation = try syntaxSpecification(TailArgumentFailureOrder.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let atLimit = try #require(compilation.layout.testActionID(named: "atLimit"))
        let belowLimit = try #require(compilation.layout.testActionID(named: "belowLimit"))
        let limit = _NativeMachineOperations.maximumRecursiveDepth
        #expect(throws: EvalError.recursionDepthExceeded(limit)) {
            try runtime.successors(for: atLimit, from: initial)
        }
        #expect(throws: EvalError.divisionByZero) {
            try runtime.successors(for: belowLimit, from: initial)
        }
        var machine = try TailArgumentFailureOrder.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.recursionDepthExceeded(limit)) {
            try machine.send(.atLimit)
        }
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.belowLimit)
        }
        #expect(machine.state == before)
    }

    @Test("an evaluated tail argument is reused after entering a deeper call")
    func evaluatedTailArgumentsAreReused() throws {
        let compilation = try syntaxSpecification(EvaluatedArgumentReuse.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "finish"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try EvaluatedArgumentReuse.Machine.makeMachine()
        try machine.send(.finish)
        #expect(machine.state.result == 0)
        #expect(try successor.state.value(for: result) == .integer(machine.state.result))
    }

    @Test("ordinary calls reuse an evaluated argument in a deeper callee")
    func ordinaryCallsReuseEvaluatedArguments() throws {
        let compilation = try syntaxSpecification(EvaluatedArgumentReuse.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "reuseOrdinary"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try EvaluatedArgumentReuse.Machine.makeMachine()
        #expect(try successor.state.value(for: result) == .integer(0))
        try machine.send(.reuseOrdinary)
        #expect(machine.state.result == 0)
    }

    @Test("LET values reuse their evaluated result inside a deeper callee")
    func letValuesReuseEvaluatedResults() throws {
        let compilation = try syntaxSpecification(EvaluatedArgumentReuse.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "reuseLet"))
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let successor = try #require(try runtime.successors(for: action, from: initial).first)
        var machine = try EvaluatedArgumentReuse.Machine.makeMachine()
        #expect(try successor.state.value(for: result) == .integer(0))
        try machine.send(.reuseLet)
        #expect(machine.state.result == 0)
    }

    @Test("an earlier body failure does not force a later argument")
    func bodyFailurePrecedesArgumentFailure() throws {
        let compilation = try syntaxSpecification(TailArgumentFailureOrder.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "earlyFailure"))
        #expect(throws: EvalError.divisionByZero) {
            try runtime.successors(for: action, from: initial)
        }
        var machine = try TailArgumentFailureOrder.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.earlyFailure)
        }
        #expect(machine.state == before)
    }

    @Test("arguments are evaluated in first-read order rather than declaration order")
    func firstReadDeterminesArgumentFailure() throws {
        let compilation = try syntaxSpecification(TailArgumentFailureOrder.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let action = try #require(compilation.layout.testActionID(named: "reverseFailure"))
        #expect(throws: EvalError.divisionByZero) {
            try runtime.successors(for: action, from: initial)
        }
        var machine = try TailArgumentFailureOrder.Machine.makeMachine()
        let before = machine.state
        #expect(throws: NativeMachineEvaluationError.divisionByZero) {
            try machine.send(.reverseFailure)
        }
        #expect(machine.state == before)
    }
    @Test("bounded calls preserve domain, argument, and body failure order in both engines")
    func boundedCallsPreserveFailureOrder() throws {
        let compilation = try syntaxSpecification(BoundedOperatorExecution.self, in: "NativeOperatorEvaluationTests.swift")
        let runtime = CompiledRuntime(program: try CompiledProgram(inputs: SourceTypeResolver().resolve(in: compilation)))
        let initial = try #require(try runtime.initialStates().first)
        let result = try #require(compilation.layout.testVariableID(named: "result"))
        let accepted = try #require(compilation.layout.testActionID(named: "accepted"))
        let successor = try #require(try runtime.successors(for: accepted, from: initial).first)
        var machine = try BoundedOperatorExecution.Machine.makeMachine()
        try machine.send(.accepted)
        #expect(machine.state.result == 7)
        #expect(try successor.state.value(for: result) == .integer(machine.state.result))

        let failures: [(String, BoundedOperatorExecution.Action, EvalError, NativeMachineEvaluationError)] = [
            ("rejected", .rejected, .recursiveArgumentOutsideDomain, .functionArgumentOutsideDomain),
            ("domainFailure", .domainFailure, .divisionByZero, .divisionByZero),
            ("argumentFailure", .argumentFailure, .noSatisfyingChoice, .noSatisfyingChoice),
            ("bodyFailure", .bodyFailure, .divisionByZero, .divisionByZero)
        ]
        for (name, nativeAction, formalError, nativeError) in failures {
            let action = try #require(compilation.layout.testActionID(named: name))
            #expect(throws: formalError) {
                try runtime.successors(for: action, from: initial)
            }
            var machine = try BoundedOperatorExecution.Machine.makeMachine()
            let before = machine.state
            #expect(throws: nativeError) { try machine.send(nativeAction) }
            #expect(machine.state == before)
        }
    }

}
