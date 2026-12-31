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
    @Test("an invariant evaluates the right operand, a branch or a negated operand only when the Boolean result needs it")
    func invariantOperandFailures() throws {
        let machines = try InvariantOperandFailureModel.initialMachines()
        let byDivisor = Dictionary(uniqueKeysWithValues: machines.map { ($0.divisor, $0) })
        let one = try #require(byDivisor[1])
        let zero = try #require(byDivisor[0])
        typealias Property = InvariantOperandFailureModel.Property
        func violated(_ machine: InvariantOperandFailureModel, _ property: Property) throws -> Bool {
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
            guard let zero = try InvariantOperandFailureModel.initialMachines()
                .first(where: { $0.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.LeftFailure], atLevel: 0) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let zero = try InvariantOperandFailureModel.initialMachines()
                .first(where: { $0.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.ConditionFailure], atLevel: 0) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            guard let zero = try InvariantOperandFailureModel.initialMachines()
                .first(where: { $0.divisor == 0 }) else { return }
            try atTrap { try zero.violatedInvariants(checking: [.Negation], atLevel: 0) }
        })
    }
    #endif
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
