import Foundation
import SwiftTLAExport
import Testing
@testable import SwiftTLACompiler

struct AlgorithmDefinitionNameExportTests {
    @Test("An algorithm calls the authored helper once and reports its own failure")
    func exportsAuthoredNameBesideAnAlgorithm() throws {
        let turn = try CheckedTurn(source: """
            @TLAModel struct NamedSteps {
                private(set) var count = #anyOf(Set([0, Int.max]))
                @TLAName("NamedSteps") @Process
                private static func run() async throws { try await advance() }
                @Step private mutating func advance() { count = Self.Increment(count) }
                static func Increment(_ value0: Int) -> Int { value0 + 1 }
            }
            """, declaration: "NamedSteps")
        let one = ConfiguredInt64.literal(1)
        #expect(try turn.definition("Increment") == "__SwiftIntAdd(value0, \(one))")
        #expect(try turn.definition("Increment_defined") == "__SwiftIntCanAdd(value0, \(one))")
        let action = try turn.definition("advance")
        #expect(action.contains("count' = Increment(count)"))
        #expect(action.components(separatedBy: "Increment(count)").count == 2)
        #expect(action.contains(#"position' = "finished""#))
        #expect(try turn.definition(turn.safety("advance")) == #"position = "advance" => Increment_defined(count)"#)
        let failure = try turn.definition(turn.failure("advance"))
        let report = try #require(failure.split(separator: "(").first)
        #expect(failure == "\(report)(count)")
        #expect(try turn.definition(String(report)) == "<<\"integerOverflow.addition\", <<value0, \(one)>>>>")
        #expect(!turn.bundle.tla.contains("resolvedFunction"))
    }
}
