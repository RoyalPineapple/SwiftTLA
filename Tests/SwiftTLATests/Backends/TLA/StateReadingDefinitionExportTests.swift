import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct StateReadingDefinitionExportTests {
    @Test("An action or process step can read a state-dependent helper by name", arguments: [false, true])
    func readsStateByName(process: Bool) throws {
        let step = process ? """
            @TLAName("Totals") @Process
            private static func run() async throws { try await advance() }
            @Step private mutating func advance() { count = Successor }
            """ : "@Action mutating func advance() { count = Successor }"
        let source = """
            @TLAModel struct Totals {
                private(set) var count = 1
                private(set) var limit = 3
                private var Successor: Int { count + 1 }
                \(step)
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "Totals")
        #expect(try turn.definition("Successor") == "count + 1")
        let action = try turn.definition("advance")
        #expect(action.contains("count' = Successor"))
        #expect(action.contains("UNCHANGED limit"))
        #expect(action.contains(#"position' = "finished""#) == process)
        #expect(!turn.bundle.tla.contains("Successor("))
        #expect(!turn.bundle.tla.contains("__Totals_state"))

        let wide = try CheckedTurn(source: source.replacingOccurrences(of: "count = 1", with: "count = Int.max"),
            declaration: "Totals")
        try expectCheckedActionReadsCount(wide, argument: "count", call: "Successor")
    }

    private func expectCheckedActionReadsCount(_ turn: CheckedTurn, argument: String, call: String) throws {
        let one = ConfiguredInt64.literal(1)
        #expect(try turn.definition("Successor") == "__SwiftIntAdd(\(argument), \(one))")
        #expect(try turn.definition("Successor_defined") == "__SwiftIntCanAdd(\(argument), \(one))")
        #expect(try turn.definition("advance").contains("count' = \(call)"))
        #expect(try turn.definition(turn.safety("advance")).contains("Successor_defined"))
        let report = try turn.definition(turn.failure("advance"))
        let name = try #require(report.split(separator: "(").first)
        #expect(try turn.definition(String(name)) == "<<\"integerOverflow.addition\", <<\(argument), \(one)>>>>")
    }

    @Test("The initializer passes the field it reads to the same helper as the action")
    func keepsStateParameterForInitializer() throws {
        let source = """
            @TLAModel struct Totals {
                private(set) var count: Int
                private(set) var limit: Int
                init() { count = 1; limit = Self.Successor(count) }
                private static func Successor(_ before: Int) -> Int { before + 1 }
                @Action mutating func advance() { count = Self.Successor(count) }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "Totals")
        #expect(turn.bundle.tla.contains("Successor(before) == before + 1\n"))
        #expect(try turn.definition("Init").contains("limit = Successor(count)"))
        #expect(try turn.definition("advance").contains("count' = Successor(count)"))
        let wide = try CheckedTurn(source: source.replacingOccurrences(of: "count = 1", with: "count = 2147483648"),
            declaration: "Totals")
        try expectCheckedActionReadsCount(wide, argument: "before", call: "Successor(count)")
    }

    @Test("A helper cannot read the old limit after a preceding assignment substitutes a new one")
    func refusesStaleSubstitutedCall() throws {
        let source = """
            @TLAModel struct Mixed {
                private(set) var count = 0
                private(set) var limit = 3
                private var Total: Int { NextValue }
                private var NextValue: Int { count < limit ? count + 1 : 0 }
                @Action mutating func advance() {
                    let candidate = limit + 1
                    limit = candidate
                    count = Total
                }
            }
            """
        let turn = try CheckedTurn(source: source, declaration: "Mixed")
        #expect(try turn.definition("Total") == "NextValue")
        #expect(try turn.definition("NextValue") == "IF count < limit THEN count + 1 ELSE 0")
        #expect(try turn.definition("advance") ==
            "LET candidate == limit + 1 IN count' = (IF count < candidate THEN count + 1 ELSE 0) /\\ limit' = candidate")
        let invalid = source.replacingOccurrences(of: "count + 1 : 0", with: "count + Total : 0")
        let result = Gate.check(source: invalid, file: "Mixed.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
