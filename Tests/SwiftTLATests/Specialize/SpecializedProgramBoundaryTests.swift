import SwiftTLAExport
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
        let checked = try CheckedTurn(source: """
            @TLAModel struct SealedRead {
                private(set) var count = 2
                @Invariant var ReadsCount: Bool { count == 2 }
            }
            """, declaration: "SealedRead")
        #expect(try checked.definition("ReadsCount") == "count = 2")
        #expect(original.behavior.invariants.first?.name == "ReadsCount")
        let expression = try #require(storage.behavior.invariants.first?.loweredQuery).expression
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
        let lower = try #require(storage.behavior.invariants.first?.loweredQuery).expression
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
        func exported(_ parameters: String) throws -> CheckedTurn {
            try CheckedTurn(source: """
                @TLAModel struct SealedCapture {
                    private(set) var count = 0
                    func ordered(\(parameters)) -> Bool {
                        func Between(_ n: Int) -> Bool { lower < n && n < upper }
                        return Between(7)
                    }
                    @Invariant var Ordered: Bool { ordered(3, 9) }
                }
                """, declaration: "SealedCapture")
        }
        let baseline = try exported("_ lower: Int, _ upper: Int")
        #expect(try baseline.definition("ordered") == "ordered_Between(7, lower, upper)")
        #expect(try baseline.definition("ordered_Between") == "lower < n /\\ n < upper")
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
        let changedRoot = try #require(reversed.behavior.invariants.first?.loweredQuery).expression
        #expect(try evaluator.evaluate(changedRoot) == .boolean(false))
        let changedCall = try #require(changedRoot.children.last?.children.last)
        let changedArguments = try changed[id].signature.arguments(changedCall.children, for: id)
        #expect(Array(changedArguments.lexicalCaptures) == Array(arguments.lexicalCaptures.reversed()))
        let mutant = try exported("_ upper: Int, _ lower: Int")
        #expect(try mutant.definition("ordered") == "ordered_Between(7, upper, lower)")
        #expect(try mutant.definition("ordered_Between") == baseline.definition("ordered_Between"))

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
        #expect(program.layout.moduleInstances.map(\.moduleName) == ["BoundaryLibrary"])
        let module = try checkedModel(source: """
            @TLALibrary enum BoundaryLibrary {
                static func Identity<T>(_ value: T) -> T { value }
            }
            @TLAModel struct BoundaryClient {
                @Invariant var IntegerUse: Bool { BoundaryLibrary.Identity(3) == 3 }
                @Invariant var BooleanUse: Bool { BoundaryLibrary.Identity(true) == true }
            }
            """, declaration: "BoundaryClient").exported()
        #expect(module.tla.contains("IntegerUse == BoundaryLibrary_Identity(3) = 3"))
        #expect(module.tla.contains("BooleanUse == BoundaryLibrary_Identity_2(TRUE) = TRUE"))
        #expect(module.tla.contains("BoundaryLibrary_Identity(value) == value"))
        #expect(module.tla.contains("BoundaryLibrary_Identity_2(value) == value"))
    }

    private func specialized(_ lowered: LoweredModule) throws -> IRProgram.Storage {
        let inputs = try SourceTypeResolver().resolve(in: lowered)
        var checker = try TypeChecker(inputs: inputs)
        return try specialize(checker.checkProgram(), inputs: inputs)
    }
}
