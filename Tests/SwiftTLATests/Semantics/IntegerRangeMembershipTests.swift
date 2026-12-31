import SwiftTLACompilerSupport
import Foundation
import ModelRunSupport
import Testing
import SwiftParser
import SwiftSyntax
@testable import SwiftTLA
@testable import SwiftTLAModelExpansion
@testable import SwiftTLACompiler

struct IntegerRangeMembershipTests {
    private static let fixtures = "IntegerRangeMembershipFixtures.swift"

    @Test("generated range membership matches independent ascending and empty bounds")
    func matchesIndependentBounds() throws {
        // A Swift range whose upper bound is below its lower bound stops the program, so `upper + 1` stays at or above
        // `lower`; `upper + 1 == lower` is the empty range.
        for lower in -3...3 {
            for upper in (lower - 1)...3 {
                for value in -4...4 {
                    var machine = IntegerRangeMembershipModel(lower: lower, upper: upper, value: value)
                    try machine.send(.check)
                    #expect(machine.result == (lower <= value && value <= upper))
                }
            }
        }
    }

    @Test("generated membership accepts a logical member beyond the enumeration width budget")
    func checksLargeRangeWithoutEnumeration() throws {
        var machine = IntegerRangeMembershipModel(lower: 0, upper: 0, value: 4)
        try machine.send(.large)
        #expect(machine.result)
    }

    @Test("formal range membership preserves child failures independently of enumeration width")
    func preservesFailures() throws {
        let source = try String(contentsOf: testSourceFile(Self.fixtures), encoding: .utf8)
        let turn = try CheckedTurn(source: source, declaration: "IntegerRangeMembershipModel",
            values: ["lower": "1", "upper": "2", "value": "2"])
        #expect(turn.bundle.usesConfiguredInt64)
        #expect(try turn.definition("large").contains("__SwiftIntLessEqual"))
        #expect(try turn.definition("check").contains("__SwiftIntLess(value,"))
        let config = try #require(turn.bundle.root.cfg)
        for name in ["overflow", "candidateFailure", "lowerFailure", "upperFailure"] {
            let safe = try turn.safety(name)
            #expect(try turn.definition(safe).contains("zero /= "))
            #expect(try turn.definition(turn.failure(name)).contains(#"<<"divisionByZero", <<zero>>>>"#))
            #expect(try turn.definition(name).contains("IF " + safe + " THEN"))
            #expect(config.contains("INVARIANT " + name + "_defined"))
        }
    }

    @Test("checked range bounds retain integer-limit and empty-range semantics")
    func integerBoundaries() throws {
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.max, Int.min) == nil)
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.min, Int.min + 1) == Int.min...(Int.min + 1))
        #expect(try _NativeMachineOperations.integerRangeBounds(Int.max - 1, Int.max) == (Int.max - 1)...Int.max)
        for lower in [Int.min, 0] {
            #expect(throws: NativeMachineEvaluationError.collectionCardinalityOverflow(.integerRange, operands: [lower, Int.max])) {
                try _NativeMachineOperations.integerRangeBounds(lower, Int.max)
            }
        }
    }
}

// A division by zero in the author's method stops the program, as it does in the app.
#if os(macOS) || os(Linux)
extension IntegerRangeMembershipTests {
    @Test("a range membership whose candidate or bound divides by zero stops the process")
    func failingMembershipStops() async {
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = IntegerRangeMembershipModel(lower: 0, upper: 0, value: 0)
            guard machine.zero == 0 else { return }
            try atTrap { try machine.send(.overflow) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = IntegerRangeMembershipModel(lower: 0, upper: 0, value: 0)
            guard machine.zero == 0 else { return }
            try atTrap { try machine.send(.candidateFailure) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = IntegerRangeMembershipModel(lower: 0, upper: 0, value: 0)
            guard machine.zero == 0 else { return }
            try atTrap { try machine.send(.lowerFailure) }
        })
        expectTrap(.division, await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            var machine = IntegerRangeMembershipModel(lower: 0, upper: 0, value: 0)
            guard machine.zero == 0 else { return }
            try atTrap { try machine.send(.upperFailure) }
        })
    }
}
#endif
