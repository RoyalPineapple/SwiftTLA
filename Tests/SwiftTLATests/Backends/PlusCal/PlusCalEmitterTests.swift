import CompilerFixtures
import Foundation
import Testing
@testable import SwiftTLA
@testable import SwiftTLACompiler
import SwiftTLAMacros

@Suite("PlusCal Algorithm renderer")
struct PlusCalEmitterTests {
    private enum ProcessStep: String, CaseIterable {
        case `repeat`
        case done
    }

    private enum ProcedureStep: String, CaseIterable {
        case enter
        case start
        case finished
    }

    private enum ProcedureName: String, CaseIterable {
        case work
    }

    private enum Node: String, FiniteTLAValueDomain {
        case left
        case right

        static var defaultValue: Self { .left }
        static let finiteValues: [Node] = [.left, .right]
    }

    @Test("Both exporters declare model values from typed algorithm state")
    func declaresTypedModelValues() throws {
        enum Member: String, CaseIterable, FiniteTLAValueDomain {
            case node
            static var defaultValue: Self { .node }
            static var finiteValues: [Self] { allCases }
            var tlaValue: TLAValue { .constant(rawValue) }
        }
        let specification = TLASpec("ModelValueDeclarations") {
            Algorithm("ModelValueDeclarations") {
                Do(TestControlLabel.stop) { Stop() }
            }.withFormalDeclarations([Variable(Var<Member>("value"), Member.node)])
        }
        let rendered = try specification.compile().productExport(registering: [Member.self])
        for bundle in [rendered.tlaBundle, try rendered.plusCalBundle()] {
            #expect(!bundle.tla.split(separator: "\n").contains { $0.hasPrefix("EXTENDS ") && $0.contains("TLC") })
            #expect(bundle.tla.contains("CONSTANTS node\n"))
            #expect(bundle.cfg.contains("CONSTANT node = node\n"))
        }
    }

    @Test("renders process declarations, source labels, and structured statements")
    func rendersProcessAlgorithm() throws {
        let count = Var<Int>("count")
        let flags = Var<Function<Node, Bool>>("flags")
        let algorithm = Algorithm("RenderedProcess") {
            Each(Node.all, fairness: .strong, scoped: { node, scope in
                let local = scope.localVar(_name: "local", initial: 0)
                While(ProcessStep.repeat, count < 2) {
                    Guard(count >= 0)
                    Assert(count < 3)
                    With(SetExpr<Int>.literal(1, 2)) { picked in
                        Assign(local, to: picked)
                    }
                    Choose(3...4) { chosen in
                        Assign(count, to: chosen)
                    }
                    If(node == .left) {
                        Assign(flags, to: flags.updating(node, to: true))
                    } else: {
                        Either {
                            Goto(ProcessStep.repeat)
                        } or: {
                            Skip()
                        }
                    }
                }
                Do(ProcessStep.done) { Stop() }
            })
        }.withFormalDeclarations([
            Variable(count, 0),
            Variable(flags, Function<Node, Bool>.literal((.left, false), (.right, false))),
            Variable(Var<String>("sentinel"), "author text")
        ])

        let rendered = try renderedSourceAlgorithmPlusCal(algorithm, registering: [Node.self])

        #expect(rendered.contains("---- MODULE RenderedProcess ----"))
        #expect(rendered.contains("count = 0"))
        #expect(rendered.contains("sentinel = \"author text\""))
        #expect(rendered.contains("(*--algorithm RenderedProcess {"))
        #expect(rendered.contains("\n\nfair+ process (pcalProcess1 \\in {\"left\", \"right\"})\nvariables\n  local = 0;\n{\n  repeat: while ((count < 2)) {\n"))
        #expect(rendered.contains("when (count >= 0);"))
        #expect(rendered.contains("assert (count < 3);"))
        // The official translator turns the nested assertion into a call to TLC!Assert.
        let header = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("EXTENDS ") })
        let modules = header.split { $0 == " " || $0 == "," }
        #expect(modules.filter { $0 == "TLC" }.count == 1)
        #expect(rendered.contains("\\in {1, 2})"))
        #expect(rendered.contains("\\in 3..4)"))
        #expect(rendered.contains("[flags EXCEPT ![self] = TRUE]"))
        #expect(rendered.contains("flags :="))
        #expect(rendered.contains("""
                      either {
                        local := __atomic_1 || count := __atomic_3;
                        goto repeat;
                      } or {
                        skip;
                        local := __atomic_1 || count := __atomic_3;
                      };
        """))
        #expect(rendered.contains("\n  done:\n    goto Done;\n"))
        #expect(rendered.contains("} *)"))
    }

    @Test("Authored labels with lexer-reserved spellings keep distinct program counters and goto targets")
    func escapedControlLabels() throws {
        enum Step: String, CaseIterable {
            case entry = "WF_entry"
            case second = "SF_second"
            case last = "_"
            case ordinary = "_WF_entry"
        }
        let compiled = try TLASpec("LabelNames") {
            Algorithm("LabelNames") {
                Do(Step.entry) { Goto(Step.second) }
                Do(Step.second) { Goto(Step.last) }
                Do(Step.last) { Goto(Step.ordinary) }
                Do(Step.ordinary) { Goto(Step.entry) }
            }
        }.compile()
        let outputs = try compiled.productExport()
        let plusCal = try outputs.plusCalBundle().root.tla
        let labels = try Step.allCases.map { step in
            try #require(compiled.layout.controlLocations.first { $0.sourceName == step.rawValue }?.formalName)
        }
        #expect(Set(labels).count == 4)
        #expect(labels.last == "_WF_entry")
        for (label, target) in zip(labels, labels.dropFirst() + [labels[0]]) {
            #expect(!label.hasPrefix("WF_") && !label.hasPrefix("SF_") && label != "_")
            #expect(plusCal.contains("\(label):\n    goto \(target);"))
            #expect(outputs.tlaBundle.root.tla.contains("\"\(label)\""))
        }
    }

    @Test("compilation prepares process identifiers for PlusCal")
    func preparesProcessIdentifiers() throws {
        let flags = Var<Function<Node, Bool>>("flags")
        let algorithm = Algorithm("ProcessIdentifier") {
            Each(Node.all) { node in
                Do(ProcessStep.done) {
                    Assign(flags, to: flags.updating(node, to: true))
                    Stop()
                }
            }
        }.withFormalDeclarations([Variable(flags, Function<Node, Bool>.literal((.left, false), (.right, false)))])

        let rendered = try renderedSourceAlgorithmPlusCal(algorithm, registering: [Node.self])

        #expect(rendered.contains("[flags EXCEPT ![self] = TRUE]"))
        #expect(rendered.contains("flags :="))
    }

    @Test("imports Integers when rendering a negative formal value")
    func rendersNegativeFormalValue() throws {
        let algorithm = Algorithm("Negative") {
            Do(TestControlLabel.stop) { Stop() }
        }.withFormalDeclarations([Variable(Var<Int>("previous"), -1)])

        let rendered = try renderedSourceAlgorithmPlusCal(algorithm)

        #expect(rendered.contains("EXTENDS Integers, Naturals, Sequences, FiniteSets"))
        #expect(rendered.contains("previous = -1"))
    }

    @Test("renders legal quantified binders in authored expressions")
    func rendersLegalQuantifiedBinder() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("QuantifiedBinder") {
            Do(TestControlLabel.stop) {
                Guard(Expr<Bool>(StateExpr.forAll(
                    .setLiteral([.int(0), .int(1)]),
                    "item_1",
                    StateExpr.variable("item_1") >= count.stateExpr
                )))
                Stop()
            }
        }.withFormalDeclarations([Variable(count, 0)])

        let compilation = try TLASpec("QuantifiedBinder") { algorithm }.compile()
        let rendered = try compilation.productExport().plusCalBundle().root.tla
        let renderedTLA = try compilation.productExport().tlaBundle.root.tla

        #expect(rendered.contains("when (\\A item_1 \\in {0, 1} : (item_1 >= count));"))
        #expect(renderedTLA.contains("\\A item_1 \\in {0, 1}"))
    }

    @Test("keeps prelude helpers outside and state helpers inside define")
    func rendersStructuredDeclarationSections() throws {
        let spec = TLASpec("Sections") {
            FormalDefinition("Bound", parameters: [], body: .value(.int(2)))
            let count = Var<Int>("count")
            Algorithm("Sections") {
                FormalDefinition(
                    "UsesCount",
                    parameters: [],
                    body: count.expr == 0,
                    plusCalPhase: .define
                )
                Do(TestControlLabel.done) { Stop() }
            }.withFormalDeclarations([Variable(count, 0)])
            Invariant("Sections") {
                FormalCall(as: Bool.self, "UsesCount") || FormalCall(as: Int.self, "Bound") == 2
            }
        }

        let rendered = try spec.compile().productExport().plusCalBundle().root.tla
        let algorithmRange = try #require(rendered.range(of: "(*--algorithm Sections"))
        let preludeRange = try #require(rendered.range(of: "Bound == 2"))
        let defineRange = try #require(rendered.range(of: "define {"))
        let stateHelperRange = try #require(rendered.range(of: "UsesCount =="))
        #expect(preludeRange.lowerBound < algorithmRange.lowerBound)
        #expect(defineRange.lowerBound < stateHelperRange.lowerBound)
    }

    @Test("checked helper declarations used by an authored guard survive PlusCal retranslation")
    func checkedGuardRetainsItsDefinition() throws {
        let count = Var<Int>("count")
        let spec = TLASpec("CheckedGuard") {
            FormalDefinition("BelowLimit", taking: Int.self) { value in (value + 1) < 3 }
            Algorithm("CheckedGuard") {
                Do(TestControlLabel.stop) {
                    Guard(FormalCall(as: Bool.self, "BelowLimit", count))
                    Stop()
                }
            }.withFormalDeclarations([Variable(count, 0)])
        }
        let rendered = try spec.compile().productExport()
        let module = try rendered.plusCalBundle().root.tla
        let algorithm = try #require(module.range(of: "(*--algorithm CheckedGuard"))
        let translation = try #require(module.range(of: "\\* BEGIN TRANSLATION"))
        let headers = module.split(separator: "\n").filter { $0.hasPrefix("LOCAL __SwiftTLACheckedCall") }
        let use = try #require(module[algorithm.upperBound..<translation.lowerBound].split(separator: "\n").first {
            $0.contains("when ") && $0.contains("__SwiftTLACheckedCall")
        }, "\(module)")
        let declaration = try #require(headers.first { header in
            let name = header.dropFirst("LOCAL ".count).prefix { $0 != "(" }
            return use.contains("\(name)(")
        }, "\(module)")
        #expect(headers.filter { $0 == declaration }.count == 1)
        #expect(module[..<algorithm.lowerBound].contains(declaration))
        #expect(rendered.tlaBundle.root.tla.contains(declaration))
    }

    @Test("renders formal definitions in their declaration section")
    func rendersDirectFormalDefinitionInDefine() throws {
        let count = Var<Int>("count")
        let algorithm = Algorithm("DirectSections") {
            FormalDefinition("Ready", taking: Int.self, plusCalPhase: .define) { _ in
                count == 0
            }
            Do(TestControlLabel.done) { Stop() }
        }.withFormalDeclarations([Variable(count, 0)])

        let rendered = try TLASpec(algorithm.model.name) {
            algorithm
            Invariant("ReadyAtOne") { FormalCall(as: Bool.self, "Ready", 1) }
        }.compile().productExport().plusCalBundle().root.tla
        let variableRange = try #require(rendered.range(of: "count = 0"))
        let defineRange = try #require(rendered.range(of: "define {"))
        let definitionRange = try #require(rendered.range(of: "Ready("))
        let actionRange = try #require(rendered.range(of: "done:"))
        #expect(variableRange.lowerBound < defineRange.lowerBound)
        #expect(defineRange.lowerBound < definitionRange.lowerBound)
        #expect(definitionRange.lowerBound < actionRange.lowerBound)
    }

    @Test("PlusCal writes state readers after their in-section callees and moves an outside call chain")
    func placesTransitiveStateReadingDefinitions() throws {
        let count = Var<Int>("count")
        let inside: Expr<Int> = FormalCall(as: Int.self, "Inside")
        let leaf: Expr<Int> = FormalCall(as: Int.self, "Leaf")
        let bridge: Expr<Int> = FormalCall(as: Int.self, "Bridge")
        let moved: Expr<Int> = FormalCall(as: Int.self, "Moved")
        let outside: Expr<Int> = FormalCall(as: Int.self, "Outside")
        let spec = TLASpec("TransitiveDefinitions") {
            FormalDefinition("Outside", parameters: [], body: bridge)
            Algorithm("TransitiveDefinitions") {
                FormalDefinition("Inside", parameters: [], body: leaf, plusCalPhase: .define)
                FormalDefinition("Leaf", parameters: [], body: count + 1, plusCalPhase: .define)
                FormalDefinition("Bridge", parameters: [], body: moved, plusCalPhase: .define)
                FormalDefinition("Moved", parameters: [], body: count + 2, plusCalPhase: .define)
                Do(TestControlLabel.done) { Stop() }
            }.withFormalDeclarations([Variable(count, 0)])
            Invariant("Witness") { inside == 1 && outside == 2 }
        }

        let source = try spec.compile().productExport().plusCalBundle().root.tla
        let algorithm = try #require(source.range(of: "(*--algorithm TransitiveDefinitions"))
        let define = try #require(source.range(of: "define {"))
        let action = try #require(source.range(of: "done:", range: define.upperBound..<source.endIndex))
        let prelude = source[..<algorithm.lowerBound]
        let section = source[define.upperBound..<action.lowerBound]
        for name in ["Moved", "Bridge", "Outside"] {
            #expect(prelude.contains("\n\(name)("))
            #expect(!section.contains("\(name)("))
        }
        let leafDefinition = try #require(section.range(of: "Leaf == (count + 1)"))
        let insideDefinition = try #require(section.range(of: "Inside == Leaf"))
        #expect(leafDefinition.lowerBound < insideDefinition.lowerBound)
    }

    @Test("renders typed properties outside the authored Algorithm", arguments: ["CountIsZero", "Len", "Spec", "Terminating"])
    func rendersTopLevelTypedProperty(name: String) throws {
        let spec = TLASpec("CompilerProperty") {
            Algorithm("Counter") {
                Do(TestControlLabel.done) { Stop() }
            }.withFormalDeclarations([Variable(Var<Int>("count"), 0)])
            Invariant(name) { StateExpr.variable("count") == 0 }
        }

        let compilation = try spec.compile()
        #expect(compilation.description.invariants == [name])
        let rendered = try compilation.productExport()
        let formalName = try #require(compilation.layout.stateProperties.first).formalName
        #expect(!["Len", "Spec", "Terminating"].contains(formalName))
        #expect(rendered.invariantNames.contains(formalName))
        #expect(try rendered.plusCalBundle().root.tla.contains("\(formalName) =="))
        #expect(rendered.tlaBundle.root.tla.contains("\(formalName) =="))
        #expect(try rendered.plusCalBundle().root.cfg?.contains("INVARIANT \(formalName)") == true)
    }

    @Test("compiled authored properties preserve their lowered identities", arguments: ["AuthoredInvariant", "Len", "Spec"])
    func compiledAuthoredPropertiesPreserveLoweredIdentities(name: String) throws {
        let source = TLASpec("PropertyIdentity") {
            Invariant("TopLevel") { true }
            Algorithm("PropertyIdentity") {
                Do(TestControlLabel.done) { Stop() }
                Invariant(name) { true }
                Eventually("AuthoredTemporal", true)
            }
        }
        let lowered = try source.loweredSourceModel()
        let closure = try ModuleLinker.resolve(root: lowered)
        let layout = DeclTable(source: lowered)
        var lowerer = Lowerer(spec: lowered, closure: closure, layout: layout)
        let semantics = try lowerer.lower()
        let sourcePlan = try #require(lowered.authoredPlusCalAlgorithmPlan)
        let plan = try lowerer.authoredPlusCalPlan(sourcePlan)

        #expect(semantics.behavior.invariants.map(\.id) == [.init(ordinal: 0), .init(ordinal: 1)])
        #expect(semantics.behavior.temporalProperties.map(\.id) == [.init(ordinal: 2)])
        #expect(plan.properties.map(\.id) == [.init(ordinal: 1), .init(ordinal: 2)])
        #expect(plan.properties.map(\.declaration.name) == [name, "AuthoredTemporal"])
        let compiled = try source.compile()
        let rendered = try compiled.productExport()
        let formalName = try #require(compiled.layout.stateProperties.first { $0.id == .init(ordinal: 1) }).formalName
        #expect(!["Len", "Spec"].contains(formalName))
        #expect(try rendered.plusCalBundle().root.tla.contains("\(formalName) =="))
    }

    @Test("compilation leaves standard process termination to the PlusCal translator")
    func plansTranslatorTermination() throws {
        let algorithm = Algorithm("TranslatorTermination") {
            Each(Node.all) { _ in
                Do(ProcessStep.done) { Stop() }
            }
            Eventually("Termination", ForAll(Node.all) { Finished($0) })
        }

        let rendered = try renderedSourceAlgorithmPlusCal(algorithm, registering: [Node.self])

        #expect(outsideTranslation(rendered).contains("Termination ==") == false)
    }

    @Test("translator termination must cover the fixed process and every family member", arguments: [false, true])
    func checksMixedProcessTermination(includeCoordinator: Bool) throws {
        let algorithm = Algorithm("MixedTermination") {
            Each(Node.all) { _ in
                Do(ProcessStep.repeat) { Stop() }
            }
            Process(id: 10) {
                Do(ProcessStep.done) { Stop() }
            }
            Eventually("Termination", includeCoordinator
                ? Finished(10) && ForAll(Node.all) { Finished($0) }
                : ForAll(Node.all) { Finished($0) })
        }

        if includeCoordinator {
            #expect(try !outsideTranslation(renderedSourceAlgorithmPlusCal(algorithm, registering: [Node.self]))
                .contains("Termination =="))
        } else {
            #expect(throws: CompilationDiagnostic.self) {
                try renderedSourceAlgorithmPlusCal(algorithm, registering: [Node.self])
            }
        }
    }

    @Test("compilation leaves standard sequential termination to the PlusCal translator")
    func plansSequentialTranslatorTermination() throws {
        let algorithm = Algorithm("SequentialTermination") {
            Do(ProcessStep.done) { Stop() }
            Eventually("Termination", Finished())
        }

        let rendered = try renderedSourceAlgorithmPlusCal(algorithm)

        #expect(outsideTranslation(rendered).contains("Termination ==") == false)
    }

    @Test("compilation rejects a custom property with the translator termination name")
    func rejectsCustomTerminationProperty() {
        let algorithm = Algorithm("CustomTermination") {
            Each(Node.all) { _ in
                Do(ProcessStep.done) { Stop() }
            }
            Eventually("Termination", true)
        }

        do {
            _ = try renderedSourceAlgorithmPlusCal(algorithm)
            Issue.record("Expected compilation to reject the duplicate rendered definition")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateRenderedModuleDefinition)
            #expect(diagnostic.stage == .rendering)
            #expect(diagnostic.actual == "a distinct property named Termination")
        } catch {
            Issue.record("Unexpected diagnostic: \(error)")
        }
    }

    @Test("a struct process reserves Termination only for its standard completion predicate")
    func checksStructProcessTerminationOwnership() throws {
        let source = """
            @TLAModel
            struct TerminatingCounter {
                var value: Int = 0

                @Process("TerminatingCounter")
                static func count() async throws { try await increment() }

                mutating func increment() { value += 1 }

                @TLAName("Termination") @Temporal var termination: TemporalProperty { .eventually(position == .finished) }
                @TLAName("CompletionAlias") @Temporal var completion: TemporalProperty { .eventually(position == .finished) }
            }
            """
        let model = try CompiledModel(source: source, declarationNamed: "TerminatingCounter")
        let bundle = try model.render().plusCalBundle()
        let surviving = outsideTranslation(bundle.tla)
        #expect(!surviving.contains("\nTermination =="))
        let alias = try #require(surviving.split(separator: "\n").first { $0.hasPrefix("CompletionAlias == <>") })
        #expect(alias.contains(#"pc = "Done""#))
        #expect(bundle.cfg.contains("PROPERTY Termination\n"))
        #expect(bundle.cfg.contains("PROPERTY CompletionAlias\n"))

        let custom = source.replacingOccurrences(of: "var termination: TemporalProperty { .eventually(position == .finished) }",
            with: "var termination: TemporalProperty { .eventually(value == 2) }")
        try #require(custom != source)
        let changed = try CompiledModel(source: custom, declarationNamed: "TerminatingCounter").render()
        let direct = try #require(changed.tlaBundle.tla.split(separator: "\n").first { $0.hasPrefix("Termination == <>") })
        #expect(direct.contains("value = 2"))
        #expect(changed.tlaBundle.cfg.contains("PROPERTY Termination\n"))
        do {
            _ = try changed.plusCalBundle()
            Issue.record("Expected the authored Termination predicate to conflict with the translator's definition.")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .duplicateRenderedModuleDefinition)
            #expect(diagnostic.stage == .rendering)
            #expect(diagnostic.actual == "a distinct property named Termination")
        }
    }

    @Test("renders nested finite-domain property binders distinctly")
    func rendersNestedFiniteDomainPropertyBindersDistinctly() throws {
        let spec = TLASpec("DistinctPropertyBinders") {
            Algorithm("DistinctPropertyBinders") {
                Do(ProcessStep.done) { Stop() }
                Invariant("Distinct") {
                    ForAll(Node.all) { first in
                        ForAll(Node.all) { second in
                            first == second
                        }
                    }
                }
            }
        }

        let rendered = try spec.compile().productExport().plusCalBundle().root.tla
        let definition = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("Distinct ==") })
        let binders = definition.components(separatedBy: "\\A ").dropFirst().compactMap { clause in
            clause.split(separator: " ").first.map(String.init)
        }

        #expect(binders.count == 2)
        #expect(Set(binders).count == 2)
        #expect(definition.contains("\(binders[0]) = \(binders[1])"))
    }

    @Test("renders nested finite-domain constraint binders distinctly")
    func rendersNestedFiniteDomainConstraintBindersDistinctly() throws {
        let spec = TLASpec("DistinctConstraintBinders") {
            Algorithm("DistinctConstraintBinders") {
                Do(ProcessStep.done) { Stop() }
                StateConstraint(
                    ForAll(Node.all) { first in
                        ForAll(Node.all) { second in
                            first == second
                        }
                    }
                )
            }
        }

        let rendered = try spec.compile().productExport().plusCalBundle().root.tla
        let definition = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("StateConstraint ==") })
        let binders = definition.components(separatedBy: "\\A ").dropFirst().compactMap { clause in
            clause.split(separator: " ").first.map(String.init)
        }

        #expect(binders.count == 2)
        #expect(Set(binders).count == 2)
    }

    @Test("#spec preserves distinct authored binder locations")
    func macroPreservesDistinctAuthoredBinderLocations() throws {
        let spec = #spec("MacroBinderLocations") {
            Algorithm("algorithm", label: "MacroBinderLocations") {
                Do(ProcessStep.done) { Stop() }
                Invariant("Distinct") {
                    ForAll(Node.all) { first in
                        ForAll(Node.all) { second in
                            first == second
                        }
                    }
                }
            }
        }

        let rendered = try spec.compile().productExport().plusCalBundle().root.tla
        let definition = try #require(rendered.split(separator: "\n").first { $0.hasPrefix("Distinct ==") })
        let binders = definition.components(separatedBy: "\\A ").dropFirst().compactMap { clause in
            clause.split(separator: " ").first.map(String.init)
        }

        #expect(binders.count == 2)
        #expect(Set(binders).count == 2)
        #expect(definition.contains("\(binders[0]) = \(binders[1])"))
    }

    @Test("compilation rejects dependencies on later PlusCal phases before rendering")
    func rejectsLaterPhaseDependencyDuringCompilation() throws {
        let spec = TLASpec("PhaseDependency") {
            FormalDefinition("Early", parameters: [], body: true, plusCalPhase: .prelude, dependsOn: ["Late"])
            FormalDefinition("Late", parameters: [], body: true, plusCalPhase: .define)
            let value = Var<Int>("value")
            Algorithm("PhaseDependency") {
                Do(TestControlLabel.stay) { Assign(value, to: value) }
            }.withFormalDeclarations([Variable(value, 0)])
        }
        do {
            _ = try spec.compile()
            Issue.record("Compilation must reject the invalid declaration phase")
        } catch let diagnostic as CompilationDiagnostic {
            #expect(diagnostic.code == .invalidAuthoredPlusCalPlan)
            #expect(diagnostic.stage == .lowering)
            #expect(diagnostic.path == "Early")
            #expect(diagnostic.actual.contains("later phase"))
        }
    }

    @Test("renders procedure parameters with compiled state names", arguments: [false, true])
    func rendersProcedureParametersWithCompiledStateNames(reservingParameterName: Bool) throws {
        let outputField = Var<Int>("output")
        let algorithm = Algorithm("Procedures") {
            Procedure(ProcedureName.work, parameters: Int.self, scoped: { value, scope in
                let offset = scope.localVar(_name: "offset", initial: 1)
                Do(ProcedureStep.enter) {
                    Assign(outputField, to: value.expr + offset.expr)
                    Return()
                }
            })
            Do(ProcedureStep.start) { Call(ProcedureName.work, with: 7) }
            Do(ProcedureStep.finished) { Stop() }
        }.withFormalDeclarations([Variable(outputField, 0)])

        let compilation = try TLASpec("Procedures") {
            if reservingParameterName { Constant("parameter0", 9) }
            algorithm
        }.compile()
        let rendered = try compilation.productExport().plusCalBundle().root.tla
        let renderedTLA = try compilation.productExport().tlaBundle.root.tla
        let parameter = reservingParameterName ? "parameter0__2" : "parameter0"
        let start = try #require(rendered.range(of: "(*--algorithm Procedures {"))
        let end = try #require(rendered.range(of: "} *)", range: start.upperBound..<rendered.endIndex))
        let authored = rendered[start.lowerBound..<end.upperBound]

        #expect(authored.contains("\n\nprocedure work(\(parameter))\nvariables\n  offset = 1;\n{\n  enter:\n"))
        #expect(authored.contains("(\(parameter) + offset)"))
        #expect(authored.contains("output :="))
        #expect(authored.contains("call work(7);"))
        #expect(authored.contains("{\n  start:"))
        #expect(renderedTLA.contains("VARIABLES pc, output, stack, \(parameter), offset"))
    }

    @Test("procedure call capture avoids authored binders and retains tail return")
    func procedureCallCaptureAvoidsAuthoredBindersAndRetainsTailReturn() throws {
        let model = AlgorithmModel(
            name: "ScheduledTailCall",
            components: [
                .shared(.init(root: "output", initialization: .value(.int(0)))),
                .procedure(.init(
                    name: "outer",
                    parameters: [],
                    components: [
                        .step(.init(label: .init(name: "enter"), statements: [
                            .letBinding(variable: .local("__atomic_0"), value: .int(1), [
                                .set(target: .root("output"), value: .variable("__atomic_0")),
                                .call(target: "inner", arguments: [.variable("output")]),
                                .return
                            ])
                        ]))
                    ]
                )),
                .procedure(.init(
                    name: "inner",
                    parameters: [.init(root: "input", initial: .int(0), swiftTypeName: "Int")],
                    components: [
                        .step(.init(label: .init(name: "enter"), statements: [.return]))
                    ]
                )),
                .step(.init(label: .init(name: "start"), statements: [
                    .call(target: "outer", arguments: [])
                ])),
                .step(.init(label: .init(name: "finished"), statements: [.stop]))
            ]
        )

        let rendered = try renderedSourceAlgorithmPlusCal(Algorithm(model: model))
        let authoredBinding = try #require(rendered.range(of: "with (__atomic_1 = 1)"))
        let capturedArgument = try #require(rendered.range(of: "with (__atomic_2 = __atomic_1)"))
        let assignment = try #require(rendered.range(of: "output := __atomic_2;"))
        let call = try #require(rendered.range(of: "call inner(__atomic_2);"))
        let tailReturn = try #require(rendered.range(of: "\n        return;\n", range: call.upperBound..<rendered.endIndex))
        #expect(authoredBinding.lowerBound < capturedArgument.lowerBound)
        #expect(capturedArgument.lowerBound < assignment.lowerBound)
        #expect(assignment.lowerBound < call.lowerBound)
        #expect(call.lowerBound < tailReturn.lowerBound)
    }

    @Test("compilation renders the authored Algorithm and its state constraint")
    func rendersAuthoredAlgorithmAndStateConstraint() throws {
        let spec = TLASpec("Retained") {
            let count = Var<Int>("count")
            Algorithm("Retained") {
                Do(TestControlLabel.stop) { Stop() }
                StateConstraint(count < 2)
            }.withFormalDeclarations([Variable(count, 0)])
        }

        let compilation = try spec.compile()
        let module = try compilation.productExport().plusCalBundle().root.tla

        #expect(module.contains("(*--algorithm Retained {"))
        // The constraint follows the translation and ends the module; the type invariant may come before it.
        let afterTranslation = try #require(module.components(separatedBy: "\\* END TRANSLATION\n").last)
        #expect(afterTranslation.hasSuffix("StateConstraint == (count < 2)\n====\n"))
        #expect(!module.contains("\\* StateConstraint"))
        #expect(compilation.description.actions.contains(where: { $0.name == "stop" }))
    }

    @Test("renders authored module context around the Algorithm comment")
    func rendersAuthoredModuleContext() throws {
        let spec = TLASpec("Context") {
            Extends(.integers)
            Constant("N", 2)
            FormalDefinition("Seed", parameters: [], body: .variable("N"))
            Symmetry("member", [1, 2] as Set<Int>)
            let count = Var<Int>("count")
            Algorithm("Context") {
                Do(TestControlLabel.stop) { Stop() }
                Invariant("Bounded") { count.expr <= 2 }
            }.withFormalDeclarations([Variable(count, 0)])
            Invariant("Seeded") { FormalCall(as: Int.self, "Seed") == 2 }
        }

        let module = try spec.compile().productExport().plusCalBundle().root.tla

        #expect(module.contains("CONSTANTS N"))
        #expect(module.contains("TLC"))
        #expect(module.contains("Seed == 2"))
        #expect(module.contains("(*--algorithm Context {"))
        #expect(module.contains("Bounded == (count <= 2)"))
        #expect(module.contains("Symmmember == Permutations({1, 2})"))
        let seed = try #require(module.range(of: "Seed == 2"))
        let algorithm = try #require(module.range(of: "(*--algorithm Context {"))
        #expect(seed.lowerBound < algorithm.lowerBound)
    }

    @Test("standard module declarations preserve canonical order")
    func standardModuleDeclarationsPreserveCanonicalOrder() throws {
        let spec = TLASpec("Modules") {
            Extends(.naturals)
            Extends(.finiteSets)
            Algorithm("Modules") {
                Do(TestControlLabel.stop) { Stop() }
            }.withFormalDeclarations([Variable(Var<Int>("count"), 0)])
        }

        #expect(spec.extendsModules == [StandardModule.integers, .naturals, .finiteSets])
        #expect(try spec.compile().productExport().plusCalBundle().root.tla.contains(
            "EXTENDS Integers, Naturals, FiniteSets, Sequences"
        ))
    }

    @Test("authored PlusCal renders mutual LET recursion from bound operator identities")
    func rendersBoundMutualLocalRecursion() throws {
        let expression = StateExpr.letIn(
            [
                LocalOperator("First", body: .recursiveCall("Second", [])),
                LocalOperator("Second", body: .recursiveCall("First", []))
            ],
            .recursiveCall("First", [])
        )
        let specification = TLASpec("MutualLocalRecursion") {
            Algorithm("MutualLocalRecursion") {
                Do(TestControlLabel.stop, when: Expr<Bool>(expression)) {
                    Stop()
                }
            }
        }

        let rendered = try specification.compile().productExport().plusCalBundle().root.tla

        #expect(rendered.contains("RECURSIVE First, Second"))
    }

    @Test("nested LET shadowing keeps recursion with the bound declaration")
    func rendersBoundNestedLocalRecursion() throws {
        let inner = LocalOperator("Repeat", body: .recursiveCall("Repeat", []))
        let outer = LocalOperator(
            "Repeat",
            body: .letIn([inner], .recursiveCall("Repeat", []))
        )
        let expression = StateExpr.letIn([outer], .recursiveCall("Repeat", []))
        let specification = TLASpec("NestedLocalRecursion") {
            Algorithm("NestedLocalRecursion") {
                Do(TestControlLabel.stop, when: Expr<Bool>(expression)) {
                    Stop()
                }
            }
        }

        let rendered = try specification.compile().productExport().plusCalBundle().root.tla

        #expect(rendered.components(separatedBy: "RECURSIVE Repeat").count == 2)
    }
}
