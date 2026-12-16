@testable import SwiftTLACompiler
import Testing
@testable import SwiftTLA

struct TLCConfigurationSelectionTests {
    @Test("an assumption-only module exports a TLC configuration without a state-machine directive")
    func rendersAssumptionOnlyConfiguration() throws {
        let rendered = try TLASpec("AssumptionOnly") {
            Constant("MaxNat", 7)
            Assume(true)
        }.compile().productExport()
        #expect(rendered.tlaBundle.tla.contains("ASSUME TRUE"))
        #expect(!rendered.tlaBundle.tla.contains("VARIABLES"))
        #expect(!rendered.tlaBundle.tla.contains("Init =="))
        #expect(rendered.tlaBundle.cfg == "CONSTANT MaxNat = 7\n")
        #expect(rendered.isAssumptionsOnly)
        #expect(!rendered.checksDeadlock)
        #expect(try rendered.tlaBundle(checking: [], checkDeadlock: false).cfg == "CONSTANT MaxNat = 7\n")
        #expect(throws: CompilationDiagnostic.self) {
            try rendered.tlaBundle(checking: [], checkDeadlock: true)
        }
    }

    @Test("validation selects declared checks without changing the emitted model")
    func selectsChecksFromRenderedModel() throws {
        let rendered = try CompiledModel(fixtureSource: """
        @TLAModel
        enum SelectedChecks {
            struct State { var x: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case Advance }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    SwiftTLA.Action("Advance") { state.x.becomes(state.x + 1) }
                    Invariant("WF_legacy") { state.x >= 0 }
                    Invariant("Nonnegative") { state.x >= 0 }
                    Eventually("Progress", state.x > 0)
                }
            }
        }
        """, declarationNamed: "SelectedChecks").render()
        let complete = try rendered.tlaBundle(checking: [], checkDeadlock: false)
        let invariant = try rendered.tlaBundle(checking: ["Nonnegative"], checkDeadlock: true)
        let temporal = try rendered.tlaBundle(checking: ["Progress"], checkDeadlock: false)
        let initialAndNext = try rendered.tlaBundle(checking: ["Nonnegative"], checkDeadlock: true, behavior: .initialAndNext)
        let escaped = try rendered.tlaBundle(checking: ["_WF_legacy"], checkDeadlock: false)
        for bundle in [complete, invariant, temporal, initialAndNext, escaped] {
            #expect(bundle.tla == rendered.tlaBundle.tla)
            #expect(bundle.imports == rendered.tlaBundle.imports)
            #expect(bundle.provenance == rendered.tlaBundle.provenance)
        }
        #expect(complete.cfg == "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nINVARIANT TypeOK\nINVARIANT __SwiftTLAEvaluationOK\n")
        #expect(invariant.cfg == "SPECIFICATION Spec\nCHECK_DEADLOCK TRUE\nINVARIANT TypeOK\nINVARIANT __SwiftTLAEvaluationOK\nINVARIANT Nonnegative\n")
        #expect(temporal.cfg == "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nINVARIANT TypeOK\nINVARIANT __SwiftTLAEvaluationOK\nPROPERTY Progress\n")
        #expect(initialAndNext.cfg == "INIT Init\nNEXT Next\nCHECK_DEADLOCK TRUE\nINVARIANT TypeOK\nINVARIANT __SwiftTLAEvaluationOK\nINVARIANT Nonnegative\n")
        #expect(escaped.cfg.hasSuffix("INVARIANT _WF_legacy\n"))
        #expect(rendered.tlaBundle.cfg.contains("INVARIANT Nonnegative\nPROPERTY Progress\n"))
        #expect(throws: CompilationDiagnostic.self) {
            try rendered.tlaBundle(checking: ["Advance"], checkDeadlock: false)
        }
        #expect(throws: CompilationDiagnostic.self) {
            try rendered.tlaBundle(checking: ["Missing"], checkDeadlock: true, behavior: .initialAndNext)
        }
    }

    @Test("explicit TLC symmetry selection never silently becomes an unreduced check")
    func rejectsUnsupportedSymmetrySelection() throws {
        let noSymmetry = try CompiledModel(fixtureSource: """
        @TLAModel
        enum NoSymmetry {
            struct State { var x: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case Stay }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    SwiftTLA.Action("Stay") { state.x.stays }
                }
            }
        }
        """, declarationNamed: "NoSymmetry").render()
        #expect(throws: CompilationDiagnostic.self) {
            _ = try noSymmetry.tlaBundle(
                checking: [], checkDeadlock: true,
                symmetryReduction: .enabled(maximumPermutationCount: 2)
            )
        }
        #expect(throws: CompilationDiagnostic.self) {
            _ = try noSymmetry.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
        }

        let declared = try CompiledModel(fixtureSource: """
        @TLAModel
        enum DeclaredSymmetry {
            enum Member: String, CaseIterable, FiniteTLAValueDomain {
                case m0, m1
                static let defaultValue: Self = .m0
                static let finiteValues: [Self] = [.m0, .m1]
                var tlaValue: TLAValue { .constant(rawValue) }
                init?(formalValue: TLAValue) {
                    guard case .constant(let value) = formalValue else { return nil }
                    self.init(rawValue: value)
                }
            }
            struct State { var x: Int = 0 }
            enum Action: String, CaseIterable, Sendable { case Stay }

            static var spec: TLASpec {
                #spec(State.self, actions: Action.self) { state in
                    SwiftTLA.Action("Stay") { state.x.stays }
                    Invariant("Nonnegative") { state.x >= 0 }
                    Eventually("Progress", state.x > 0)
                    Constant("m0", Member.m0)
                    Constant("m1", Member.m1)
                    Symmetry("Members", Set(Member.all))
                }
            }
        }
        """, declarationNamed: "DeclaredSymmetry").render()
        #expect(try declared.tlaBundle(
            checking: ["Nonnegative"], checkDeadlock: true,
            symmetryReduction: .enabled(maximumPermutationCount: 2)
        ).cfg.contains("SYMMETRY SymmMembers\n"))
        #expect(throws: CompilationDiagnostic.self) {
            _ = try declared.tlaBundle(
                checking: ["Progress"], checkDeadlock: false,
                symmetryReduction: .enabled(maximumPermutationCount: 2)
            )
        }
        #expect(throws: CompilationDiagnostic.self) {
            _ = try declared.tlaBundle(symmetryReduction: .enabled(maximumPermutationCount: 2))
        }
        #expect(throws: CompilationDiagnostic.self) {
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
            viewOperators: ["Visible"], postconditionOperators: ["Complete"])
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
        let modifiers = try selected.selectingView("Visible").selectingPostcondition("Complete")
        let output = try modifiers.render(usesSymmetryReduction: false)
        #expect(output.hasSuffix("INVARIANT First\nVIEW Visible\nPOSTCONDITION Complete\n"))
    }

    @Test("the complete selection has one line per directive and ends in one newline")
    func rendersCompleteSelection() throws {
        let configuration = TLCConfiguration(specificationName: "Behavior", declarations: [], checkDeadlock: false,
            intrinsicInvariants: ["TypeOK"], invariants: ["Second", "First"], reachabilityProperties: ["Witness"],
            properties: [], refinements: ["Steps"], initialAndNextRefinements: ["Steps"], symmetry: ["Nodes"],
            view: "Visible", postcondition: "Complete")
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
        POSTCONDITION Complete

        """)
    }

    @Test("configuring a reference retains its verbatim directive bytes")
    func preservesReferenceConfigurationBytes() throws {
        let configuration = TLCConfiguration(start: .declared,
            declarations: [.external("INIT Start\nNEXT Move"), .external(""),
                .external("\\* keep  spacing"), .external("CONSTRAINT Bound"),
                .external("INVARIANT First\nINVARIANT WF_legacy")],
            checkDeadlock: true, invariants: ["Last"],
            properties: ["Progress"], symmetry: [], postcondition: "Complete")
        #expect(try configuration.render(usesSymmetryReduction: false) == #"""
        CHECK_DEADLOCK TRUE
        INIT Start
        NEXT Move

        \* keep  spacing
        CONSTRAINT Bound
        INVARIANT First
        INVARIANT WF_legacy
        INVARIANT Last
        PROPERTY Progress
        POSTCONDITION Complete

        """#)

        let empty = TLCConfiguration(assumptionsOnly: true, declarations: [], checkDeadlock: false,
            invariants: [], properties: [], symmetry: [])
        #expect(try empty.render(usesSymmetryReduction: false).isEmpty)
    }
}
