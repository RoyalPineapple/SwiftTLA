import SwiftParser
import ModelRunSupport
import Testing
@testable import SwiftTLA
import SwiftTLAMacros
@testable import SwiftTLACompiler

/// Generated predicates use Swift's `&&`, `||`, `!` and `?:`: the left operand or condition is
/// evaluated first, the other operand only when it decides the result, and the failure of an
/// evaluated operand stops the process.
@Suite("Generated Boolean operators evaluate operands in order and surface an evaluated operand's failure")
struct GeneratedBooleanOperatorTests {
    @Test("conjunction, disjunction, negation and conditional emit Swift operators over one local function per node")
    func emittedOperators() throws {
        let truth = IRExpr(operation: .value(.boolean(true)), resultType: .bool, children: [])
        let falsity = IRExpr(operation: .value(.boolean(false)), resultType: .bool, children: [])
        let negation = IRExpr(operation: .not, resultType: .bool, children: [falsity])
        let disjunction = IRExpr(operation: .or, resultType: .bool, children: [truth, negation])
        let conditional = IRExpr(operation: .ifThenElse, resultType: .bool, children: [truth, falsity, truth])
        let root = IRExpr(operation: .and, resultType: .bool, children: [disjunction, conditional])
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
        // LeftFailure, ConditionFailure and Negation evaluate `1 / divisor` with divisor 0: see the exit tests below.
    }

    #if os(macOS) || os(Linux)
    @Test("an invariant that evaluates a quotient by zero stops the process")
    func invariantOperandFailureStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let zero = try InvariantOperandFailureModel.Machine.initialMachines()
                .first(where: { $0.state.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.LeftFailure], atLevel: 0) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let zero = try InvariantOperandFailureModel.Machine.initialMachines()
                .first(where: { $0.state.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.ConditionFailure], atLevel: 0) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let zero = try InvariantOperandFailureModel.Machine.initialMachines()
                .first(where: { $0.state.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.Negation], atLevel: 0) }
        })
    }
    #endif

    private static func emitter() throws -> SwiftEmitter {
        let compilation = try TLASpec(name: "BooleanOperators", variables: [], actions: [], invariants: []).compile()
        let program = try IRProgram(inputs: SourceTypeResolver().resolve(in: compilation))
        return SwiftEmitter(model: try MacroCompilation(program: program, surface: GeneratedSurface(typeName: "BooleanOperators")))
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

/// Each invariant guards or exposes a quotient by `divisor`, which is 0 or 1.
@TLAModel
struct InvariantOperandFailureModel {
    private(set) var divisor: Int = #anyOf(0...1)

    // The action changes nothing, so every start is its own successor.
    @Action mutating func stay() throws {
        try #when(true)
    }

    @TLAName("GuardedDisjunction") @Invariant var guardedDisjunction: Bool { divisor == 0 || 1 / divisor == 1 }
    @TLAName("GuardedConjunction") @Invariant var guardedConjunction: Bool { divisor != 0 && 1 / divisor == 1 }
    @TLAName("LeftFailure") @Invariant var leftFailure: Bool { 1 / divisor == 1 || divisor == 0 }
    @TLAName("SelectedBranch") @Invariant var selectedBranch: Bool { divisor == 0 ? divisor == 0 : 1 / divisor == 1 }
    @TLAName("ConditionFailure") @Invariant var conditionFailure: Bool { 1 / divisor == 1 ? divisor == 1 : divisor == 0 }
    @TLAName("Negation") @Invariant var negation: Bool { !(1 / divisor == 2) }
}
