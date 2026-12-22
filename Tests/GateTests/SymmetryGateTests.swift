import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct SymmetryGateTests {
    @Test func aPermutationIsOffByDefaultAndOnlySelectedForSafety() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels/SymmetryConformanceModels.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        try #require(result.models.count == 4)
        for (index, model) in result.models.enumerated() {
            let exported = try model.exported()
            let members = (0..<(index + 2)).map { "m\($0)" }.joined(separator: ", ")
            #expect(exported.tla.contains("memberSymmetry == Permutations({\(members)})"))
            #expect(!exported.configuration.contains("SYMMETRY"))
            let selection = try exported.checks.selecting([], checkDeadlock: false, symmetry: TLAName("memberSymmetry"))
            #expect(selection.contains("SYMMETRY memberSymmetry\n"))
            #expect(throws: ExportedConfiguration.SelectionError.unknownSymmetry(TLAName("unknown")!)) {
                try exported.checks.selecting([], checkDeadlock: false, symmetry: TLAName("unknown"))
            }
        }
    }

    @Test func independentSetsUseSeparatePermutations() throws {
        let result = Gate.check(source: """
            @TLAModel struct Product {
                enum Member: CaseIterable { case a, b, c }
                let left: Set<Member>
                let right: Set<Member>
                private(set) var chosen = false
                @Symmetry var groups: (Set<Member>, Set<Member>) { (left, right) }
                @Action mutating func choose() { chosen = true }
                @Temporal var progress: TemporalProperty { .eventually(chosen) }
            }
            """, file: "Product.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.first).exported()
        #expect(exported.tla.contains("groups == Permutations(left) \\union Permutations(right)"))
        #expect(throws: ExportedConfiguration.SelectionError.symmetryWithLiveness) {
            try exported.checks.selecting([TLAName("progress")!], checkDeadlock: false, symmetry: TLAName("groups"))
        }
    }

    @Test func primitiveSettingsCanDefinePermutationsButCannotReduceTLCStates() throws {
        let result = Gate.check(source: """
            @TLAModel struct Product {
                let left: Set<Int>
                let right: Set<String>
                private(set) var chosen = false
                @Symmetry var groups: (Set<Int>, Set<String>) { (left, right) }
                @Action mutating func choose() { chosen = true }
            }
            """, file: "Product.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.first).exported()
        #expect(exported.tla.contains("groups == Permutations(left) \\union Permutations(right)"))
        #expect(!exported.configuration.contains("SYMMETRY"))
        let groups = try #require(TLAName("groups"))
        #expect(throws: ExportedConfiguration.SelectionError.primitiveSymmetry(groups)) {
            try exported.checks.selecting([], checkDeadlock: false, symmetry: groups)
        }
    }

    @Test func changingStateCannotDefinePermutations() {
        let result = Gate.check(source: """
            @TLAModel struct Mutable {
                enum Member: CaseIterable { case a, b }
                private(set) var current: Set<Member> = [.a, .b]
                @Symmetry var group: Set<Member> { current }
                @Action mutating func shrink() { current = [.a] }
            }
            """, file: "Mutable.swift")
        #expect(result.diagnostics.contains { $0.message.contains("sets of model values") })
    }
}
