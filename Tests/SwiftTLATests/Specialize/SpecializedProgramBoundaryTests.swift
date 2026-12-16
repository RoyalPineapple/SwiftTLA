import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct SpecializedProgramBoundaryTests {
    @Test("The publication boundary rejects a checked operand with an unknown type or a dangling state ID",
          arguments: [false, true])
    func rejectsMalformedExecutableOperand(dangling: Bool) throws {
        let count = Var<Int>("count")
        let model = TLASpec("SealedRead") {
            Variable(count, 2)
            Invariant("ReadsCount") { count.stateExpr == 2 }
        }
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

    @Test("The publication boundary rejects a capture count outside a specialized LET signature",
          arguments: [false, true])
    func rejectsInvalidLocalCaptureCount(excessive: Bool) throws {
        let definition = FormalOperatorDefinition(name: "AtLeast", parameters: [.value("minimum", typeName: "Int")],
            body: .letIn([
                LocalOperator("Raise", parameters: ["n"], body: .ifThenElse(
                    .lessThan(.variable("n"), .variable("minimum")), .variable("minimum"), .variable("n")))
            ], .operatorApplication(.reference("Raise", arity: 1), [.value(.int(2))])))
        let call = StateExpr.operatorApplication(.reference("AtLeast", arity: 1), [.value(.variable("count"))])
        let model = TLASpec(name: "SealedCapture", variables: [.init(name: "count", initial: .int(0))],
            actions: [.init(name: "advance", body: .assign(.named("count"), call))],
            invariants: [], formalOperatorDefinitions: [definition])
        var storage = try specialized(try model.compile())
        let original = try IRProgram(sealing: storage)
        #expect(try original.renderModule().renderedModuleSource.contains("AtLeast(minimum) == (LET Raise(n) =="))
        let local = try #require(storage.localFunctionNames.first(where: { $0.value == "Raise" })?.key)
        let scope = try #require(storage.localFunctionScopes[local])
        #expect(scope.capturedParameterCount == 1)
        let parameterCount = original[local].parameters.count
        let captureCount = excessive ? parameterCount + 1 : -1
        storage.localFunctionScopes[local] = .init(declaringFunctions: scope.declaringFunctions,
            capturedParameterCount: captureCount)
        do {
            _ = try IRProgram(sealing: storage)
            Issue.record("Published a LET scope with an invalid capture count")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.path == "function[\(local.ordinal)].localScope")
            #expect(diagnostic.actual == "capture count \(captureCount) is outside 0...\(parameterCount)")
        }
    }

    @Test("A linked untyped operator can specialize for both integer and Boolean operands before publication")
    func permitsLinkedPolymorphism() throws {
        let library = TLASpec("BoundaryLibrary") {
            FormalDefinition("Identity", parameters: [.value("value")], body: StateExpr.variable("value"))
        }
        let model = TLASpec("BoundaryClient") {
            let imports = Instance("Library", of: library)
            imports
            Invariant("IntegerUse") { imports.call("Identity", .int(3)) == 3 }
            Invariant("BooleanUse") { imports.call("Identity", .bool(true)) == true }
        }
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
