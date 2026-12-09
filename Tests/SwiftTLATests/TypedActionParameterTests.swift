import SwiftTLACompilerSupport
import Foundation
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLANativeCompiler

struct TypedActionParameterTests {
    @Test("Finite bound action calls form the complete generated TLA transition relation")
    func finiteBoundCallsRejectMissingOrChangedInvocation() throws {
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(
            in: syntaxSpecification(BoundOrderedAssignment.self, in: "TypedActionParameterFixtures.swift")))
        let module = try program.renderModule().renderedModuleSource
        #expect(module.contains("Next ==\n  \\/ select__0\n  \\/ select__1"))

        let specification = try syntaxSource(BoundOrderedAssignment.self, in: "TypedActionParameterFixtures.swift")
        let step = try #require(specification.sourceAtomicSteps.first)
        let sourceBinding = try #require(step.bindings.first)
        for members in [[2, 10], [-2, -1], [Int.min, 0], [Int.max, 0],
                        [-2_000_000_000, 0], [1_000_000_000_000_000_000, 0]] {
            var varied = specification
            varied.sourceAtomicSteps = [AtomicStep(model: step.model,
                bindings: [ActionBinding(name: sourceBinding.name,
                    domain: .value(.set(Set(members.map(TLAValue.int)))),
                    generatedSwiftType: sourceBinding.generatedSwiftType)])]
            let variedProgram = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: varied.compile()))
            let binding = try #require(variedProgram.behavior.actions.first?.bindings.first)
            try #require(binding.literalMembers == nil)
            let runtime = CompiledRuntime(program: variedProgram)
            let initial = try #require(try runtime.initialStates().first)
            let successors = try runtime.successors(from: initial)
            #expect(Set(successors.map(\.arguments)) == Set(members.map { [CompiledValue.integer($0)] }))
            do {
                _ = try variedProgram.renderModule()
                var emitter = NativeSwiftEmitter(model: try MacroCompilation(
                    typeName: "BoundOrderedAssignment", program: variedProgram))
                _ = try emitter.machineMembers()
            } catch {
                Issue.record("Valid quantified Int members \(members) failed their output check: \(error)")
            }
        }
    }

    @Test("A bound ordered assignment keeps its source value through both emitted action routes")
    func boundOrderedAssignmentOutputRejectsRerouting() throws {
        let specification = try syntaxSource(BoundOrderedAssignment.self, in: "TypedActionParameterFixtures.swift")
        let program = try CompiledProgram(inputs: SourceTypeResolver().resolve(in: specification.compile()))
        let action = try #require(program.behavior.actions.first)

        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("TypedActionParameterFixtures.swift")
        let syntax = Parser.parse(source: try String(contentsOf: fixture, encoding: .utf8))
        let declaration = try #require(syntax.statements.compactMap {
            $0.item.as(EnumDeclSyntax.self)
        }.first { $0.name.text == "BoundOrderedAssignment" })
        let compiled = try TLASpecVerifier.parseAndVerify(declaration)
        var emitter = NativeSwiftEmitter(model: compiled)
        let members = try emitter.machineMembers()
        #expect(members.contains { $0.as(FunctionDeclSyntax.self)?.name.text == "_visitUpdates0" })
        let api = try #require(compiled.api.actions.first)

        let module = try program.renderModule().renderedModuleSource
        let formalBinder = try #require(program.binderNames[action.bindings[0].binder])
        #expect(module.split(separator: "\n").filter { $0.hasPrefix("select(\(formalBinder)) == ") }.count == 1)
        let machine = try BoundOrderedAssignment.Machine.makeMachine()
        #expect(try machine.actionCandidates() == [.select(member: 1), .select(member: 2)])
        for member in [1, 2] {
            var selected = machine
            try selected.send(.select(member: member))
            #expect(selected.state.value == member && selected.state.copied == member)
            #expect(try machine.formalCall(for: .select(member: member)) ==
                FormalActionCall(name: "select", arguments: [.int(member)]))
        }
        #expect(api.bindings.count == 1)
    }

    @Test("A typed step argument retains its domain, formal call, and assigned result")
    func declaredParametersPreserveNativeAndFormalBindings() throws {
        let machine = try TypedParameterSelection.Machine.makeMachine()
        #expect(try machine.enabledActions() == [.choose(selection: 1), .choose(selection: 2)])
        let result = try #require(TLAStateProjection.Token(validating: "result"))
        for selection in [1, 2] {
            var next = machine
            try next.send(.choose(selection: selection))
            #expect(next.state.result == selection + 1)
            #expect(try machine.formalCall(for: .choose(selection: selection)) ==
                FormalActionCall(name: "choose", arguments: [.int(selection)]))
            #expect(try next.formalProjection(of: next.snapshot).value(for: result) == .int(selection + 1))
        }
    }

    @Test("Evaluation failures quantify every typed action argument and remain selected")
    func parameterizedEvaluationFailuresCoverEveryInvocation() throws {
        let rendered = try compiledFixture(TypedParameterSelection.self, in: "TypedActionParameterFixtures.swift").render()
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n")
        #expect(definitions.contains("__SwiftTLAOverflowOperands0(selection) == <<selection, 1>>"))
        #expect(definitions.contains { $0.hasPrefix("__SwiftTLAAnyEvaluationFailure0(selection) == ") })
        #expect(definitions.contains(#"__SwiftTLAEvaluationOK == ~((\E selection \in {1, 2}: __SwiftTLAAnyEvaluationFailure0(selection)))"#))
        let selected = try rendered.checkSelection(checking: [], checkDeadlock: false)
        #expect(selected.intrinsicInvariantNames == ["__SwiftTLAEvaluationOK"])
        let cfg = try #require(rendered.tlaBundle(checking: [], checkDeadlock: false).root.cfg)
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))
    }

    @Test("Symbolic parameter failures retain the action guard and domain")
    func symbolicEvaluationFailuresUseGuardedDomain() throws {
        let scenario = try #require(BoundStepEnabledness.Machine.validationScenarios().first)
        let rendered = try compiledFixture(BoundStepEnabledness.self, in: "EnablednessFixtures.swift").render(validation: scenario)
        let definitions = rendered.tlaBundle.root.tla.split(separator: "\n")
        #expect(definitions.contains { $0.hasPrefix("__SwiftTLAOverflowFailure0(amount) == (((count < 2)) = TRUE /\\ ") })
        #expect(definitions.contains("__SwiftTLAOverflowOperands0(amount) == <<count, amount>>"))
        #expect(definitions.contains { $0.hasPrefix("__SwiftTLAAnyEvaluationFailure0(amount) == ") })
        #expect(definitions.contains(#"__SwiftTLAEvaluationOK == ~((\E amount \in choices: __SwiftTLAAnyEvaluationFailure0(amount)))"#))
        let cfg = try #require(rendered.tlaBundle(checking: [], checkDeadlock: false).root.cfg)
        #expect(cfg.contains("INVARIANT __SwiftTLAEvaluationOK\n"))
    }
}

extension TypedActionParameterTests {
    @Test("collection updates accept typed keys and replacement parameters")
    func collectionUpdatesPreserveParameters() throws {
        let machine = try CollectionParameterUpdates.Machine.makeMachine()
        #expect(try machine.enabledActions().count == 4)
        let table = try #require(TLAStateProjection.Token(validating: "table"))
        let partial = try #require(TLAStateProjection.Token(validating: "partial"))
        let sequence = try #require(TLAStateProjection.Token(validating: "sequence"))
        for key in CollectionParameterUpdates.Key.allCases {
            for value in [1, 2] {
                var next = machine
                try next.send(.replace(key: key, value: value))
                #expect(next.state.table[key] == value)
                #expect(next.state.partial == [key: value])
                #expect(next.state.sequence.element(at: 0) == value)
                #expect(next.state.sequence.element(at: 1) == 0)
                #expect(try machine.formalCall(for: .replace(key: key, value: value)) ==
                    FormalActionCall(name: "replace", arguments: [.string(key.rawValue), .int(value)]))
                let projected = try next.formalProjection(of: next.snapshot)
                #expect(projected.value(for: table) == .function([
                    .string("first"): .int(key == .first ? value : 0),
                    .string("second"): .int(key == .second ? value : 0)
                ]))
                #expect(projected.value(for: partial) == .function([.string(key.rawValue): .int(value)]))
                #expect(projected.value(for: sequence) == .function([.int(0): .int(value), .int(1): .int(0)]))
            }
        }
    }
}

// These calls exercise the public protocol boundary without expression wrappers.
extension TypedActionParameterTests {
    @Test("Collection inputs and callbacks preserve typed parameter expressions")
    func collectionInputsAcceptTypedParameters() {
        let value = ActionParameter("value", values: [1, 2])
        let flag = ActionParameter("flag", values: [false, true])
        let members = Var("members", SetExpr<Int>(1, 2))
        let sequence = Var<TupleExpr<Int>>("sequence")
        #expect(members.mapping(file: "test", line: 1, column: 1) { _ in value }.stateExpr == members.expr.mapping(file: "test", line: 1, column: 1) { _ in value.expr }.stateExpr)
        #expect(members.union(members).stateExpr == members.expr.union(members.expr).stateExpr)
        #expect(sequence.concatenating(sequence).stateExpr == sequence.expr.concatenating(sequence.expr).stateExpr)
        #expect(SetExpr<Int>.literal(value, value + 1).stateExpr == .setLiteral([value.stateExpr, (value + 1).stateExpr]))
        #expect(TupleExpr<Int>.literal(value, 3).stateExpr == .tupleLiteral([value.stateExpr, 3.stateExpr]))
        #expect(Exists(in: members, file: "test", line: 1, column: 1) { _ in flag }.stateExpr ==
            Exists(in: members.expr, file: "test", line: 1, column: 1) { _ in flag.expr }.stateExpr)
    }
}
