@testable import SwiftTLACompiler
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

    @Test("symmetry can select a step refinement while a specification refinement stays unreduced")
    func selectsOnlyStepRefinementsWithSymmetry() throws {
        let configuration = TLCConfiguration(declarations: [], checkDeadlock: true,
            invariants: [], properties: [], refinements: ["Steps", "FairBehavior"],
            initialAndNextRefinements: ["Steps"], symmetry: ["Nodes"])
        let steps = try configuration.selecting(["Steps"], checkDeadlock: true).selectingSymmetry("Nodes")
        let output = try steps.render(usesSymmetryReduction: true)
        #expect(output.contains("PROPERTY Steps\n"))
        #expect(output.contains("SYMMETRY Nodes\n"))
        #expect(throws: CompilationDiagnostic.self) { try configuration.selectingSymmetry("Nodes") }
    }

    @Test("independent property passes retain their selected behavior and configuration declarations")
    func retainsBehaviorAcrossPasses() throws {
        let configuration = TLCConfiguration(behavior: .initialAndNext,
            declarations: [.constant("N", .int(3)), .constraint("Bound")], checkDeadlock: true,
            invariants: ["TypeOK"], properties: ["Progress"], symmetry: ["Nodes"])
        let temporal = try configuration.selecting(["Progress"], checkDeadlock: true)
        #expect(temporal.behavior == .initialAndNext)
        #expect(try temporal.render(usesSymmetryReduction: true) == """
        INIT Init
        NEXT Next
        CHECK_DEADLOCK TRUE
        CONSTANT N = 3
        CONSTRAINT Bound
        PROPERTY Progress

        """)
        let specification = try temporal.selecting(["Progress"], checkDeadlock: true, behavior: .specification)
        #expect(try specification.render(usesSymmetryReduction: false).hasPrefix("SPECIFICATION Spec\n"))
        #expect(configuration.behavior == .initialAndNext)
        for (selection, directive) in [(temporal, "INIT Init\nNEXT Next\n"),
                                       (specification, "SPECIFICATION Spec\n")] {
            let output = try selection.render(usesSymmetryReduction: false)
            try #require(output.components(separatedBy: directive).count == 2)
        }
    }

    @Test("check selection preserves constants, constraints, and declaration order while disabling symmetry")
    func preservesConfigurationDeclarations() throws {
        let configuration = TLCConfiguration(
            declarations: [.constant("N", .int(3)), .constant("Text", .string("a  b")), .constraint("Bound")], checkDeadlock: true,
            invariants: ["Second", "First"], properties: ["Progress"], symmetry: ["Nodes"],
            viewOperators: ["Visible"])
        let selected = try configuration.selecting(["First", "Second"], checkDeadlock: false)
        #expect(try selected.render(usesSymmetryReduction: false) == """
        SPECIFICATION Spec
        CHECK_DEADLOCK FALSE
        CONSTANT N = 3
        CONSTANT Text = "a  b"
        CONSTRAINT Bound
        INVARIANT Second
        INVARIANT First

        """)
        #expect(try !configuration.render(usesSymmetryReduction: true).contains("SYMMETRY"))
        #expect(try configuration.render(usesSymmetryReduction: true).contains("PROPERTY Progress\n"))
        #expect(try selected.render(usesSymmetryReduction: true).hasSuffix("SYMMETRY Nodes\n"))
        let modifiers = try selected.selectingView("Visible")
        let output = try modifiers.render(usesSymmetryReduction: false)
        #expect(output.hasSuffix("INVARIANT First\nVIEW Visible\n"))
    }

    @Test("the complete selection has one line per directive and ends in one newline")
    func rendersCompleteSelection() throws {
        let configuration = TLCConfiguration(specificationName: "Behavior", declarations: [], checkDeadlock: false,
            intrinsicInvariants: ["TypeOK"], invariants: ["Second", "First"], reachabilityProperties: ["Witness"],
            properties: [], refinements: ["Steps"], initialAndNextRefinements: ["Steps"], symmetry: ["Nodes"],
            view: "Visible")
        #expect(try configuration.render(usesSymmetryReduction: true) == """
        SPECIFICATION Behavior
        CHECK_DEADLOCK FALSE
        INVARIANT TypeOK
        INVARIANT Second
        INVARIANT First
        INVARIANT Witness
        PROPERTY Steps
        SYMMETRY Nodes
        VIEW Visible

        """)
    }

    @Test func emptyAssumptionConfigurationHasNoDirectives() throws {
        let empty = TLCConfiguration(assumptionsOnly: true, declarations: [], checkDeadlock: false,
            invariants: [], properties: [], symmetry: [])
        #expect(try empty.render(usesSymmetryReduction: false).isEmpty)
    }
}
