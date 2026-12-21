import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct ValidationOperationTests {
    private func export(_ file: String) throws -> [ExportedModule] {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels")
        let result = Gate.check(source: try String(contentsOf: directory.appendingPathComponent(file), encoding: .utf8), file: file)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try result.models.map { try $0.exported() }
    }

    @Test func configuredSetsKeepTheirElementType() throws {
        let processes = try export("ConfiguredProcesses.swift")
        #expect(processes.count == 3)
        #expect(processes.allSatisfy { $0.tla.contains("selected = {}") })
        let subsets = try export("NonEmptySubsetSelection.swift")
        #expect(subsets.first?.tla.contains("SUBSET members") == true)
    }

    @Test func aQualifiedProcessUsesItsTypedDomain() throws {
        let modules = try export("MixedStepComposition.swift")
        let module = try #require(modules.first)
        #expect(module.tla.contains("{\"only\"}"))
        #expect(module.tla.contains("advance("))
    }

    @Test func aWrongSetElementTypeIsRefused() {
        let result = Gate.check(source: """
            @TLAModel struct Counter {
                private(set) var chosen = Set<Int>([true])
                @Action mutating func clear() { chosen = [] }
            }
            """, file: "Counter.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func assertionsUseTheCurrentStateAndCheckEveryChoice() throws {
        let modules = try export("ParameterizedAtomicSteps.swift")
        let module = try #require(modules.first)
        #expect(module.configuration.contains("INVARIANT select_defined"))
        #expect(module.configuration.contains("INVARIANT transfer_defined"))
        let result = Gate.check(source: """
            @TLAModel struct Picks {
                private(set) var total = 0
                @Action mutating func add() throws {
                    try #when(total < 3)
                    let n = try #oneOf(0...2)
                    total += n
                    assert(total < 4)
                }
                @Action mutating func rejected() throws {
                    assert(total != 0)
                    try #when(false)
                }
                @Action mutating func skipped() throws {
                    try #when(false)
                    assert(1 / total > 0)
                }
            }
            """, file: "Picks.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let picks = try #require(result.models.first).exported()
        #expect(picks.tla.contains("total < 3 =>"))
        #expect(picks.tla.contains("\\A n \\in 0..2 : total + n < 4"))
        #expect(picks.tla.contains("rejected_defined == total /= 0"))
        #expect(picks.tla.contains("skipped_defined == FALSE =>"))
    }

    @Test func anAssertionRequiresTheStandardBooleanForm() {
        for condition in ["1", #"true, "ignored""#] {
            let result = Gate.check(source: """
                @TLAModel struct BadAssertion {
                    private(set) var count = 0
                    @Action mutating func step() { assert(\(condition)) }
                }
                """, file: "BadAssertion.swift")
            #expect(result.models.isEmpty)
            #expect(!result.diagnostics.isEmpty)
        }
    }
}

extension ValidationOperationTests {
    @Test func comparisonKeepsDistinctAssertionsUnderTheirOwnGuards() throws {
        let result = Gate.check(source: """
            @TLAModel struct GuardedAssertions {
                private(set) var value = 0
                @Action mutating func update() throws {
                    try #when(value < 5)
                    assert(value >= 0)
                    value += 1
                    assert(value != 3)
                }
            }
            """, file: "GuardedAssertions.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exportedForComparison()
        let names = try #require(module.checks.assertionChecks.values.first)
        #expect(names.map(\.text) == ["update_assertion0", "update_assertion1"])
        #expect(module.tla.contains("update_assertion0 == value < 5 => value >= 0"))
        let second = try #require(module.tla.split(whereSeparator: \.isNewline).first { $0.hasPrefix("update_assertion1 ==") })
        #expect(second.contains("value < 5") && second.contains("value >= 0") && second.contains("value + 1 /= 3"))
        #expect(names.allSatisfy(module.checks.invariants.contains))
    }
}
