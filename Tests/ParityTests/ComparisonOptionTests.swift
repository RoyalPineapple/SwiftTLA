import SwiftTLA
import Testing
@testable import UpstreamParity

struct ComparisonOptionTests {
    private let source = """
        @TLAModel struct Choice {
            enum Member: CaseIterable { case a, b }
            private(set) var chosen = false
            @TLAName("MemberSymmetry") @Symmetry var group: Set<Member> { Set(Member.all) }
            @TLAName("IsChosen") @StateView var observed: Bool { chosen }
            @Fair @Action mutating func choose() { chosen = true }
            @Fair(.each) @Action mutating func skip(urgent: Bool) {}
            @TLAName("Progress") @Fairness var required: FairnessRule<Action> { .excluding([.skip]) }
        }
        """

    @Test func independentSearchesKeepTheViewAndActivateOnlyRequestedReductions() throws {
        let run = try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice",
            symmetry: "SymmMemberSymmetry", view: "observed", profile: "Progress")
        #expect(run.tlaBundle.cfg.contains("SPECIFICATION Progress\n"))
        #expect(run.tlaBundle.cfg.contains("VIEW IsChosen\n"))
        #expect(run.tlaBundle.cfg.contains("SYMMETRY MemberSymmetry\n"))
        let graph = try run.tlaBundle(checking: [], checkDeadlock: false, symmetryReduction: .disabled, behavior: nil)
        #expect(graph.cfg.contains("SPECIFICATION Progress\n"))
        #expect(graph.cfg.contains("VIEW IsChosen\n"))
        #expect(!graph.cfg.contains("SYMMETRY "))
        let safety = try run.tlaBundle(checking: [], checkDeadlock: false,
            symmetryReduction: .enabled(maximumPermutationCount: 2), behavior: .initialAndNext)
        #expect(safety.cfg.contains("INIT Init\nNEXT Next\n"))
        #expect(safety.cfg.contains("VIEW IsChosen\n"))
        #expect(safety.cfg.contains("SYMMETRY MemberSymmetry\n"))
    }

    @Test func aMissingOptionNeverSelectsAnotherDeclaration() {
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", symmetry: "SymmUnknown")
        }
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", view: "chosen")
        }
        #expect(throws: EvidenceFormatError.self) {
            try CheckedGraphSpecification(source: source, file: "Choice.swift", declaration: "Choice", profile: "Unknown")
        }
    }
}
