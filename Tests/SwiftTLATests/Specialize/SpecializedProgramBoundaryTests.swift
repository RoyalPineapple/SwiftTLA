import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct SpecializedProgramBoundaryTests {
    @Test("The publication boundary rejects a checked operand with an unknown type or a dangling state ID",
          arguments: [false, true])
    func rejectsMalformedExecutableOperand(dangling: Bool) throws {
        let model = TLASpec(name: "SealedRead", variables: [.init(name: "count", initial: .int(2))], actions: [],
            invariants: [.init(name: "ReadsCount", body: .equal(.variable("count"), .int(2)))])
        var storage = try specialized(try model.compile())
        let original = try IRProgram(sealing: storage)
        #expect(try original.renderModule().renderedModuleSource.contains("ReadsCount == (count = 2)"))
        let expression = try #require(storage.behavior.invariants.first?.predicate.expression)
        let read = try #require(expression.children.first)
        guard case .stateVariable(let valid) = read.operation else {
            Issue.record("Expected the emitted predicate to have a checked state read")
            return
        }
        let target = dangling ? VariableID(ordinal: storage.layout.variables.count) : valid
        let mutant = IRExpr(operation: .stateVariable(target), resultType: dangling ? .int : .unknown, children: [])
        storage.behavior = storage.behavior.map { root in
            guard root.hasSameOccurrence(as: expression) else { return root }
            return IRExpr(operation: root.operation, resultType: root.resultType, children: [mutant] + Array(root.children.dropFirst()))
        }
        do {
            _ = try IRProgram(sealing: storage)
            Issue.record("Published a malformed state operand from a real specialized invariant")
        } catch let diagnostic as CompilationDiagnostic {
            if dangling {
                #expect(diagnostic.path == "expression.variable[\(target.ordinal)]")
                #expect(diagnostic.actual == "no state declaration for the read")
            } else {
                #expect(diagnostic.code == .unresolvedGeneratedValueShape)
                #expect(diagnostic.path == "nativeMachine.expression.stateVariable")
            }
        }
    }

    @Test("A PlusCal exit cannot jump to a declared label owned by a different procedure")
    func rejectsForeignControlOwner() throws {
        let model = try compiledFixture(ScopedControlProjectionMachine.self, in: "ScopedControlProjectionFixtures.swift")
        var storage = try specialized(model.specification)
        _ = try IRProgram(sealing: storage)
        let plan = try #require(storage.authoredAlgorithm)
        let source = try #require(plan.sequentialSteps.last)
        let target = try #require(plan.procedures.flatMap(\.steps).first?.label)
        let sourceLocation = try #require(storage.layout.controlLocation(source.label))
        let targetLocation = try #require(storage.layout.controlLocation(target))
        try #require(sourceLocation.owner != targetLocation.owner)
        let altered = CompiledAuthoredPlusCalStep(label: source.label, statements: [.goto(target)], loopCondition: source.loopCondition)
        storage.authoredAlgorithm = .init(algorithmName: plan.algorithmName, name: plan.name, sequentialFairness: plan.sequentialFairness,
            shared: plan.shared, procedures: plan.procedures, processes: plan.processes,
            sequentialSteps: Array(plan.sequentialSteps.dropLast()) + [altered], properties: plan.properties,
            translatorOwnedPropertyNames: plan.translatorOwnedPropertyNames)
        do {
            _ = try IRProgram(sealing: storage)
            Issue.record("Published an exit to a declaration owned by another procedure")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "authoredPlusCal.sequentialSteps")
            #expect(diagnostic.actual == "exit \(target.ordinal) belongs to a different or missing control owner")
        }
    }

    @Test("A local call retains lexical argument identity, and publication rejects an omitted argument")
    func bindsLexicalArguments() throws {
        let local = LocalOperator("Between", parameters: ["n"], body: .and(
            .lessThan(.variable("lower"), .variable("n")), .lessThan(.variable("n"), .variable("upper"))))
        let written = StateExpr.letValue("lower", .int(3), .letValue("upper", .int(9),
            .letIn([local], .operatorApplication(.reference("Between", arity: 1), [.value(.int(7))]))))
        let model = TLASpec(name: "SealedCapture", variables: [.init(name: "count", initial: .int(0))],
            actions: [], invariants: [.init(name: "Ordered", body: written)])
        let storage = try specialized(try model.compile())
        let original = try IRProgram(sealing: storage)
        let lower = try #require(storage.behavior.invariants.first?.predicate.expression)
        let upper = try #require(lower.children.last)
        let call = try #require(upper.children.last)
        guard case .letValue = lower.operation, case .letValue = upper.operation, case .call(let id) = call.operation else {
            Issue.record("Expected a call inside the two lexical bindings")
            return
        }
        let arguments = try original[id].signature.arguments(call.children, for: id)
        #expect(arguments.formals.count == 1)
        #expect(arguments.lexicalCaptures.count == 2)
        #expect(arguments.callbackCaptures.isEmpty)
        #expect(try original.renderModule().renderedModuleSource.contains("Between(7, lower, upper)"))
        let evaluator = IREvaluator(variableValues: [:], operators: .init(), functions: original.functions)
        #expect(try evaluator.evaluate(lower) == .boolean(true))

        func replacingArguments(_ operands: [IRExpr]) -> IRProgram.Storage {
            let changedCall = IRExpr(operation: call.operation, resultType: call.resultType, children: operands)
            let changedUpper = IRExpr(operation: upper.operation, resultType: upper.resultType,
                                      children: [upper.children[0], changedCall])
            let changedLower = IRExpr(operation: lower.operation, resultType: lower.resultType,
                                      children: [lower.children[0], changedUpper])
            var changed = storage
            changed.behavior = storage.behavior.map { $0.hasSameOccurrence(as: lower) ? changedLower : $0 }
            return changed
        }

        let reversed = replacingArguments(Array(arguments.formals) + Array(arguments.lexicalCaptures.reversed()))
        let changed = try IRProgram(sealing: reversed)
        let changedRoot = try #require(reversed.behavior.invariants.first?.predicate.expression)
        #expect(try evaluator.evaluate(changedRoot) == .boolean(false))
        #expect(try changed.renderModule().renderedModuleSource.contains("Between(7, upper, lower)"))

        do {
            _ = try IRProgram(sealing: replacingArguments(Array(call.children.dropLast())))
            Issue.record("Published a local call with a missing lexical argument")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "nativeMachine.call[\(id.ordinal)]")
            #expect(diagnostic.actual == "expected 3 operands, found 2")
        }
    }

    @Test("A linked untyped operator can specialize for both integer and Boolean operands before publication")
    func permitsLinkedPolymorphism() throws {
        // A linked Swift helper has one typed signature, so the untyped operator is written in the formal core.
        let library = TLASpec(name: "BoundaryLibrary", variables: [], actions: [], invariants: [],
            formalOperatorDefinitions: [.init(name: "Identity", parameters: [.value("value")], body: .variable("value"))])
        let imports = FormalModuleInstance("Library", of: library)
        let model = TLASpec(name: "BoundaryClient", variables: [], actions: [], invariants: [
            .init(name: "IntegerUse", body: .equal(imports.call("Identity", .int(3)), .int(3))),
            .init(name: "BooleanUse", body: .equal(imports.call("Identity", .bool(true)), .bool(true)))
        ], moduleInstances: [imports])
        let program = try Pipeline.typedIR(model.compile(), types: SourceTypeResolver())
        #expect(Set(program.functions.map(\.resultType)) == [.int, .bool])
        let module = try program.renderModule()
        #expect(module.imports.map(\.name) == ["BoundaryLibrary"])
        #expect(module.renderedModuleSource.contains("Library!Identity(3)"))
        #expect(module.renderedModuleSource.contains("Library!Identity(TRUE)"))
    }

    private func specialized(_ lowered: LoweredModule) throws -> IRProgram.Storage {
        let inputs = try SourceTypeResolver().resolve(in: lowered)
        var checker = try TypeChecker(inputs: inputs)
        return try specialize(checker.checkProgram(), inputs: inputs)
    }
}
