import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct InitialOrderGateTests {
    private func exported(_ source: String) throws -> String {
        let result = Gate.check(source: source, file: "Starts.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported().tla
    }

    @Test func aDependentStartChecksEveryInitialChoiceBeforeUsingIt() throws {
        let source = """
            @TLAModel struct Divide {
                private(set) var quotient: Int
                private(set) var divisor: Int
                init() {
                    divisor = #anyOf([0, 1])
                    quotient = 2 / divisor
                }
            }
            """
        let tla = try exported(source)
        #expect(!tla.contains("ASSUME"))
        #expect(tla.contains("EXTENDS Integers, TLC"))
        let choice = try #require(tla.range(of: "divisor \\in {0, 1}"))
        let check = try #require(tla.range(of: "IF divisor /= 0 THEN SwiftDiv(2, divisor) ELSE Assert(FALSE"))
        #expect(choice.upperBound < check.lowerBound)
    }

    @Test func dependentChoiceDomainsFollowTheFieldsReadThroughHelpers() throws {
        let source = """
            @TLAModel struct Count {
                private(set) var index: Int
                private(set) var items: [Int]
                var size: Int { items.count }
                var lastIndex: Int { size - 1 }
                init() {
                    items = #anyOf(Array.all(of: [1, 2], counts: [1, 2]))
                    index = #anyOf(0...lastIndex)
                }
            }
            """
        let tla = try exported(source)
        #expect(tla.contains("ASSUME {1, 2} \\subseteq Nat"))
        #expect(!tla.contains("ASSUME 0 <= lastIndex"))
        let choice = try #require(tla.range(of: "items \\in SwiftArrays"))
        let check = try #require(tla.range(of: "IF 0 <= lastIndex THEN 0..lastIndex ELSE Assert(FALSE"))
        #expect(choice.upperBound < check.lowerBound)
    }

    @Test func aCycleHasNoFirstValue() {
        let source = """
            @TLAModel struct Cycle {
                private(set) var first: Int
                private(set) var second: Int
                init() {
                    first = second
                    second = first
                }
            }
            """
        let result = Gate.check(source: source, file: "Cycle.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("its starting value before using it") })
    }
}
