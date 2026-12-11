import SwiftParser
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLANativeCompiler

/// Generated predicates use Swift's `&&`, `||`, `!` and `?:`: the left operand or condition is
/// evaluated first, the other operand only when it decides the result, and the failure of an
/// evaluated operand surfaces.
@Suite("Generated Boolean operators evaluate operands in order and surface an evaluated operand's failure")
struct GeneratedBooleanOperatorTests {
    @Test("conjunction, disjunction, negation and conditional emit Swift operators over one local function per node")
    func emittedOperators() throws {
        let truth = CompiledExpression(operation: .value(.boolean(true)), resultType: .bool, children: [])
        let falsity = CompiledExpression(operation: .value(.boolean(false)), resultType: .bool, children: [])
        let negation = CompiledExpression(operation: .not, resultType: .bool, children: [falsity])
        let disjunction = CompiledExpression(operation: .or, resultType: .bool, children: [truth, negation])
        let conditional = CompiledExpression(operation: .ifThenElse, resultType: .bool, children: [truth, falsity, truth])
        let root = CompiledExpression(operation: .and, resultType: .bool, children: [disjunction, conditional])
        var emitter = try Self.emitter()
        let source = try emitter.booleanExpression(root, state: "state.", substitutions: [:], activeFunctions: [])
        // Ordinals are given in first-use order: each node's operands before the node itself.
        let bool = nativeBoolType
        #expect(Self.normalized(source) == Self.normalized("""
            (try { () throws -> \(bool) in
            func _predicate2() throws -> \(bool) {
                return try _predicate0() && _predicate1()
            }
            func _predicate0() throws -> \(bool) {
                return try _predicate3() || _predicate4()
            }
            func _predicate3() throws -> \(bool) {
                return true
            }
            func _predicate4() throws -> \(bool) {
                return try !_predicate5()
            }
            func _predicate5() throws -> \(bool) {
                return false
            }
            func _predicate1() throws -> \(bool) {
                return try _predicate3() ? _predicate5() : _predicate3()
            }
            return try _predicate2()
            }())
            """))
        #expect(!Parser.parse(source: source).hasError)
    }

    @Test("an invariant evaluates the right operand, a branch or a negated operand only when the Boolean result needs it")
    func invariantOperandFailures() throws {
        let machines = try InvariantOperandFailureModel.Machine.initialMachines()
        let byDivisor = Dictionary(uniqueKeysWithValues: machines.map { ($0.state.divisor, $0) })
        let one = try #require(byDivisor[1])
        let zero = try #require(byDivisor[0])
        typealias Property = InvariantOperandFailureModel.Machine.Property
        func violated(_ machine: InvariantOperandFailureModel.Machine, _ property: Property) throws -> Bool {
            try machine.violatedInvariants(checking: [property], atLevel: 0) == [property]
        }
        // With divisor 1 every operand evaluates and every invariant holds.
        for property in Property.allCases { #expect(try !violated(one, property)) }
        // With divisor 0 a quotient fails exactly where it is evaluated.
        #expect(try !violated(zero, .GuardedDisjunction))
        #expect(try violated(zero, .GuardedConjunction))
        #expect(try !violated(zero, .SelectedBranch))
        let failure = NativeMachineEvaluationError.divisionByZero
        #expect(throws: failure) { try violated(zero, .LeftFailure) }
        #expect(throws: failure) { try violated(zero, .ConditionFailure) }
        #expect(throws: failure) { try violated(zero, .Negation) }
    }

    private static func emitter() throws -> NativeSwiftEmitter {
        let compilation = try TLASpec(name: "BooleanOperators", variables: [], actions: [], invariants: []).compile()
        let behavior = CompiledBehavior(
            checkDeadlock: compilation.semantics.behavior.checkDeadlock, parameterDomains: [:],
            checkingRegisterInitializations: [:], validationScenarios: [], initializations: [], initialInvariant: nil,
            actions: [], enabledActionIndices: [], enabledActionDependencies: [:], invariants: [],
            reachabilityProperties: [], temporalProperties: [], fairness: compilation.semantics.behavior.fairness,
            fairnessProfiles: [], constraint: nil, actionConstraint: nil, assume: nil)
        let program = CompiledProgram(identity: compilation.identity, moduleMetadata: compilation.moduleMetadata,
            moduleImports: compilation.moduleImports, formalModuleReplacements: [],
            requiredStandardModules: compilation.requiredStandardModules, layout: compilation.layout,
            behavior: behavior, refinements: [], generatedRefinements: [], enums: .init(), projections: [],
            variableTypes: [:], checkingRegisterTypes: [:], bindingTypes: [:], binderNames: [:],
            functions: [], authoredAlgorithm: nil)
        return NativeSwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "BooleanOperators")))
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Each invariant guards or exposes a quotient by `divisor`, which is 0 or 1.
@TLAModel
private enum InvariantOperandFailureModel: Sendable {
    struct State {
        var divisor: Int
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "InvariantOperandFailureModel") { (scope: SpecificationScope) in
            let state = State.initially(in: scope, divisor: .oneOf(IntRange(0, through: 1)))
            Do(Action.stay) {
                Assign(state.divisor, to: state.divisor)
            }
            Invariant("GuardedDisjunction") { state.divisor == 0 || 1 / state.divisor == 1 }
            Invariant("GuardedConjunction") { state.divisor != 0 && 1 / state.divisor == 1 }
            Invariant("LeftFailure") { 1 / state.divisor == 1 || state.divisor == 0 }
            Invariant("SelectedBranch") { If(state.divisor == 0, then: state.divisor == 0, else: 1 / state.divisor == 1) }
            Invariant("ConditionFailure") { If(1 / state.divisor == 1, then: state.divisor == 1, else: state.divisor == 0) }
            Invariant("Negation") { !(1 / state.divisor == 2) }
        }
    }
}
