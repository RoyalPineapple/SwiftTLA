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

    /// The soundness review's two models: each picks the least of the members, by name, and the owner it misses
    /// is a violation for one member only. Under `SYMMETRY` TLC reported no error for both.
    @Test(arguments: [
        "pick = [#choose(from: Self.members) { _ in true }]",
        "pick = least"
    ])
    func aSymmetryIsRefusedWhenAChoicePicksTheLeastOfItsValues(_ step: String) throws {
        let map = step == "pick = least"
        let least = """
            private var least: TotalMap<Member, Bool> {
                    #choose(from: TotalMap<Member, Bool>.all(from: Self.members, to: Self.flags)) { m in Self.members.contains { m[$0] } }
                }
            """
        let result = Gate.check(source: """
            @TLAModel struct ChooseSym {
                enum Member: CaseIterable { case b, a }
                private static let members = Set<Member>([.a, .b])
                private static let flags = Set<Bool>([false, true])
                @Symmetry var memberSymmetry: Set<Member> { Set(Member.allCases) }
                private(set) var owner: Member = #anyOf(Member.allCases)
                private(set) var started = false
                private(set) var pick: \(map ? "TotalMap<Member, Bool> = TotalMap(repeating: false)" : "Set<Member> = []")
                \(map ? least : "")
                @Action mutating func choose() throws {
                    try #when(!started)
                    started = true
                    \(step)
                }
                @Invariant var ownerCheck: Bool { !started || \(map ? "!pick[owner]" : "pick.contains(owner)") }
            }
            """, file: "ChooseSym.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let exported = try #require(result.models.first).exported()
        let symmetry = try #require(TLAName("memberSymmetry"))
        #expect(throws: ExportedConfiguration.SelectionError.orderedChoiceSymmetry(symmetry)) {
            try exported.checks.selecting([], checkDeadlock: false, symmetry: symmetry)
        }
        #expect(throws: Never.self) { try exported.checks.selecting([], checkDeadlock: false) }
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

    static func refusal(_ source: String) throws -> (message: String, text: String, line: Int) {
        let result = Gate.check(source: source, file: "Symmetric.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        return (diagnostic.message, String(decoding: Array(source.utf8)[diagnostic.span.utf8], as: UTF8.self), diagnostic.line)
    }

    @Test func aValueBelongsToOneSymmetry() throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct Symmetric {
                enum Member: String, CaseIterable { case a, b }
                private(set) var value = 0
                @Symmetry var first: Set<Member> { Set(Member.allCases) }
                @Symmetry var second: Set<Member> { Set(Member.allCases) }
            }
            """)
        #expect(message == "`second` permutes `.a`, which the symmetry `first` permutes too. Each value belongs to one symmetry.")
        #expect(text == "Set(Member.allCases)")
        #expect(line == 5)
    }

    @Test func theTwoSetsOfASymmetryCannotShareAValue() throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct Symmetric {
                @In([[1, 2], [1]]) let nodes: Set<Int>
                @In([[2, 3]]) let data: Set<Int>
                private(set) var value = 0
                @Symmetry var groups: (Set<Int>, Set<Int>) { (nodes, data) }
            }
            """)
        #expect(message == "Both sets of `groups` can hold `2`. The two sets are permuted separately, so no value can be in both.")
        #expect(text == "data")
        #expect(line == 5)
    }

    @Test(arguments: ["[[1], []]", "Set.all(subsetsOf: [1, 2])"])
    func aSymmetricSetCannotBeEmpty(_ values: String) throws {
        let (message, text, line) = try Self.refusal("""
            @TLAModel struct Symmetric {
                @In(\(values)) let members: Set<Int>
                private(set) var value = 0
                @Symmetry var group: Set<Int> { members }
            }
            """)
        #expect(message == "`members` can be empty, and a symmetry permutes a nonempty set. Leave the empty set out of its `@In` values.")
        #expect(text == "members")
        #expect(line == 4)
    }

    /// A symmetry permutes atomic values; a set of arrays has none to swap.
    @Test func aSymmetricSetHoldsAtomicValues() throws {
        let (message, text, _) = try Self.refusal("""
            @TLAModel struct Symmetric {
                @In([[[1], [2]]]) let members: Set<[Int]>
                private(set) var value = 0
                @Symmetry var group: Set<[Int]> { members }
            }
            """)
        #expect(message.contains("sets of model values, integers, strings or Booleans"))
        #expect(text == "members")
    }

    @Test func disjointNonemptySetsAreAccepted() {
        let result = Gate.check(source: """
            @TLAModel struct Symmetric {
                enum Member: String, CaseIterable { case a, b }
                @In([[1], [1, 2]]) let nodes: Set<Int>
                @In([[3]]) let data: Set<Int>
                @In([[4, 5]]) let spare: Set<Int>
                private(set) var value = 0
                @Symmetry var groups: (Set<Int>, Set<Int>) { (nodes, data) }
                @Symmetry var others: Set<Int> { spare }
                @Symmetry var members: Set<Member> { Set(Member.allCases) }
            }
            """, file: "Symmetric.swift")
        #expect(result.diagnostics.isEmpty, "\(result.diagnostics)")
    }
}
