import Foundation
import SwiftTLAGateCore
import SwiftTLAExport
import Testing
@testable import UpstreamParity
@testable import SwiftTLA

struct TLCConfigurationSelectionTests {
    @Test("validation selects declared checks without changing the emitted model")
    func selectsChecksFromRenderedModel() throws {
        let rendered = try CheckedGraphSpecification(source: """
        @TLAModel
        struct SelectedChecks {
            private(set) var x: Int = 0

            // Add one in the checked 64-bit representation, preserving its safety check in every selection.
            @TLAName("Advance") @Action mutating func advance() { x += (3_000_000_000 - 2_999_999_999) }

            @TLAName("WF_legacy") @Invariant var legacy: Bool { x >= 0 }
            @TLAName("Nonnegative") @Invariant var nonnegative: Bool { x >= 0 }
            @TLAName("Progress") @Temporal var progress: TemporalProperty { .eventually(x > 0) }
        }
        """, file: "Selection.swift", declaration: "SelectedChecks")
        let complete = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let invariant = try rendered.tlaBundle(checking: ["Nonnegative"], checkDeadlock: true)
        let temporal = try rendered.tlaBundle(checking: ["Progress"], checkDeadlock: false)
        let initialAndNext = try rendered.tlaBundle(checking: ["Nonnegative"], checkDeadlock: true, symmetryReduction: .disabled, behavior: .initialAndNext)
        let escaped = try rendered.tlaBundle(checking: ["_WF_legacy"], checkDeadlock: false)
        for bundle in [complete, invariant, temporal, initialAndNext, escaped] {
            #expect(bundle.tla == rendered.tlaBundle.tla)
            #expect(bundle.imports == rendered.tlaBundle.imports)
            #expect(bundle.provenance == rendered.tlaBundle.provenance)
        }
        let spec = "SPECIFICATION Spec\n"
        let initial = "INIT Init\nNEXT Next\n"
        let safety = "INVARIANT Advance_defined\n"
        let types = "INVARIANT TypeOK\n"
        let positive = "INVARIANT Nonnegative\n"
        let noDeadlock = "CHECK_DEADLOCK FALSE\n"
        #expect(complete.cfg == spec + safety + types + noDeadlock)
        #expect(invariant.cfg == spec + safety + positive + types + "CHECK_DEADLOCK TRUE\n")
        #expect(temporal.cfg == spec + safety + types + "PROPERTY Progress\n" + noDeadlock)
        #expect(initialAndNext.cfg == initial + safety + positive + types + "CHECK_DEADLOCK TRUE\n")
        #expect(escaped.cfg == spec + safety + "INVARIANT _WF_legacy\n" + types + noDeadlock)
        #expect(rendered.tlaBundle.cfg.contains(positive + types + "PROPERTY Progress\n"))
        #expect(throws: EvidenceFormatError.self) {
            try rendered.tlaBundle(checking: ["Advance"], checkDeadlock: false)
        }
        #expect(throws: EvidenceFormatError.self) {
            try rendered.tlaBundle(checking: ["Missing"], checkDeadlock: true, symmetryReduction: .disabled, behavior: .initialAndNext)
        }
    }

    @Test("explicit TLC symmetry selection never silently becomes an unreduced check")
    func rejectsUnsupportedSymmetrySelection() throws {
        let noSymmetry = try CheckedGraphSpecification(source: """
        @TLAModel
        struct NoSymmetry {
            private(set) var x: Int = 0

            @TLAName("Stay") @Action mutating func stay() throws { try #when(true) }
        }
        """, file: "Selection.swift", declaration: "NoSymmetry")
        #expect(throws: EvidenceFormatError.self) {
            _ = try noSymmetry.tlaBundle(
                checking: [], checkDeadlock: true,
                symmetryReduction: .enabled(maximumPermutationCount: 2)
            )
        }
        #expect(throws: EvidenceFormatError.self) {
            _ = try noSymmetry.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
        }

        let declared = try CheckedGraphSpecification(source: """
        @TLAModel
        struct DeclaredSymmetry {
            enum Member: CaseIterable { case m0, m1 }

            private(set) var x: Int = 0

            @TLAName("Stay") @Action mutating func stay() throws { try #when(true) }

            @TLAName("Nonnegative") @Invariant var nonnegative: Bool { x >= 0 }
            @TLAName("Progress") @Temporal var progress: TemporalProperty { .eventually(x > 0) }
            @TLAName("Members") @Symmetry var members: Set<Member> { Set(Member.allCases) }
        }
        """, file: "Selection.swift", declaration: "DeclaredSymmetry")
        #expect(try declared.tlaBundle(
            checking: ["Nonnegative"], checkDeadlock: true,
            symmetryReduction: .enabled(maximumPermutationCount: 2)
        ).cfg.contains("SYMMETRY Members\n"))
        #expect(throws: ExportedConfiguration.SelectionError.symmetryWithLiveness) {
            _ = try declared.tlaBundle(
                checking: ["Progress"], checkDeadlock: false,
                symmetryReduction: .enabled(maximumPermutationCount: 2)
            )
        }
        #expect(throws: ExportedConfiguration.SelectionError.symmetryWithLiveness) {
            _ = try declared.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
        }
        #expect(throws: EvidenceFormatError.self) {
            _ = try declared.tlaBundle(
                checking: ["Nonnegative"], checkDeadlock: true,
                symmetryReduction: .enabled(maximumPermutationCount: 0)
            )
        }
    }

    private func configuration() throws -> ExportedConfiguration {
        let source = """
            @TLAModel struct Abstract {
                private(set) var value = 0
                @Action mutating func clear() { value = 0 }
            }
            @TLAModel struct Selection {
                enum Node: CaseIterable { case a, b }
                let N: Int
                let Text: String
                private(set) var value = 0
                @Fair(.each) @Action mutating func clear(node: Node) { value = 0 }
                @Fairness var Behavior: FairnessRule<Action> { .excluding([.clear]) }
                @Symmetry var Nodes: Set<Node> { Set(Node.allCases) }
                @StateView var Visible: Int { value }
                @Constraint var Bound: Bool { value <= N }
                @Invariant var Second: Bool { value >= 0 }
                @Invariant var First: Bool { value < N }
                @Reachable var Witness: Bool { value == 0 }
                @Temporal var Progress: TemporalProperty { .eventually(value == 0) }
                @Refinement(behavior: .initialAndNext) var Steps: Abstract { Abstract(value: value) }
                @Refinement var FairBehavior: Abstract { Abstract(value: value) }
            }
            """
        let result = Gate.check(source: source, file: "Selection.swift", values: ["N": "3", "Text": #""a  b""#])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first { $0.name.swift == "Selection" })
        return try model.exported().checks
    }

    private let nodes = TLAName("Nodes")!
    private let progress = TLAName("Progress")!
    private let first = TLAName("First")!
    private let second = TLAName("Second")!
    private let steps = TLAName("Steps")!

    @Test("symmetry can select a step refinement while a specification refinement stays unreduced")
    func selectsOnlyStepRefinementsWithSymmetry() throws {
        let configuration = try configuration()
        let output = try configuration.selecting([steps], checkDeadlock: true, symmetry: nodes)
        #expect(output.contains("PROPERTY Steps\n"))
        #expect(output.contains("SYMMETRY Nodes\n"))
        #expect(!output.contains("PROPERTY FairBehavior"))
        #expect(throws: ExportedConfiguration.SelectionError.symmetryWithLiveness) {
            try configuration.selecting([steps, TLAName("FairBehavior")!], checkDeadlock: true, symmetry: nodes)
        }
    }

    @Test("independent property passes retain their selected behavior and configuration declarations")
    func retainsBehaviorAcrossPasses() throws {
        let configuration = try configuration()
        let temporal = try configuration.selecting([progress], checkDeadlock: true, behavior: .initialAndNext)
        #expect(temporal == """
        INIT Init
        NEXT Next
        CONSTANT a = a
        CONSTANT b = b
        CONSTANT N = 3
        CONSTANT Text = "a  b"
        INVARIANT TypeOK
        PROPERTY Progress
        CONSTRAINT Bound
        CHECK_DEADLOCK TRUE

        """)
        let specification = try configuration.selecting([progress], checkDeadlock: true, behavior: .specification)
        #expect(specification == temporal.replacingOccurrences(of: "INIT Init\nNEXT Next\n", with: "SPECIFICATION Spec\n"))
        #expect(try configuration.selecting([progress], checkDeadlock: true, behavior: .initialAndNext) == temporal)
    }

    @Test("check selection preserves constants, constraints, and declaration order while disabling symmetry")
    func preservesConfigurationDeclarations() throws {
        let configuration = try configuration()
        let selected = try configuration.selecting([first, second], checkDeadlock: false)
        #expect(selected == """
        SPECIFICATION Spec
        CONSTANT a = a
        CONSTANT b = b
        CONSTANT N = 3
        CONSTANT Text = "a  b"
        INVARIANT Second
        INVARIANT First
        INVARIANT TypeOK
        CONSTRAINT Bound
        CHECK_DEADLOCK FALSE

        """)
        let temporal = try configuration.selecting([first, second, progress], checkDeadlock: false)
        #expect(!temporal.contains("SYMMETRY"))
        #expect(temporal.contains("PROPERTY Progress\n"))
        let reduced = try configuration.selecting([first, second], checkDeadlock: false, symmetry: nodes)
        #expect(reduced.hasSuffix("SYMMETRY Nodes\nCHECK_DEADLOCK FALSE\n"))
        let view = try configuration.selecting([first, second], checkDeadlock: false, view: TLAName("Visible"))
        #expect(view.hasSuffix("VIEW Visible\nCHECK_DEADLOCK FALSE\n"))
    }

    @Test("the complete selection has one line per directive and ends in one newline")
    func rendersCompleteSelection() throws {
        let configuration = try configuration()
        let output = try configuration.selecting([first, second, steps, TLAName("Witness")!], checkDeadlock: false,
            symmetry: nodes, view: TLAName("Visible"), profile: TLAName("Behavior"))
        #expect(output == """
        SPECIFICATION Behavior
        CONSTANT a = a
        CONSTANT b = b
        CONSTANT N = 3
        CONSTANT Text = "a  b"
        INVARIANT Second
        INVARIANT First
        INVARIANT TypeOK
        PROPERTY Steps
        CONSTRAINT Bound
        SYMMETRY Nodes
        VIEW Visible
        INVARIANT Witness_unreached
        CHECK_DEADLOCK FALSE

        """)
    }

    @Test func emptyAssumptionConfigurationHasNoDirectives() throws {
        let empty = try checkedModel(source: """
            @TLAModel struct Assumptions {
                @Assumption var valid: Bool { true }
            }
            """, declaration: "Assumptions").exported()
        #expect(empty.configuration.isEmpty)
        #expect(try empty.checks.selecting([], checkDeadlock: false).isEmpty)
    }
}
