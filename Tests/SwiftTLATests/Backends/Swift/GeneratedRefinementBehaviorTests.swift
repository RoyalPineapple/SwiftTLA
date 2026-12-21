import Foundation
import SwiftParser
import SwiftSyntax
import SwiftTLA
import SwiftTLAExport
import SwiftTLAGateCore
import Testing
@testable import UpstreamParity

@Suite("Generated refinement behavior")
struct GeneratedRefinementBehaviorTests {
    private let fixture = "GeneratedRefinementBehaviorFixtures.swift"
    private let counter = "../../Sources/UpstreamParity/ValidationModels/ConfiguredCounter.swift"

    private func source(_ file: String) throws -> String {
        try String(contentsOf: testSourceFile(file), encoding: .utf8)
    }

    /// Check additional mappings on the original source model. The same reader checks
    /// the setting and field order, types and target ownership as for a written property.
    private func mapping(
        _ model: String, in file: String, configuration: some GeneratedModelConfiguration,
        importing files: [String], properties: String
    ) throws -> TLAModuleBundle {
        let text = try source(file)
        let parsed = Parser.parse(source: text)
        let original = try #require(parsed.statements.compactMap { $0.item.as(StructDeclSyntax.self) }.first { $0.name.text == model })
        let extra = Parser.parse(source: "struct Added {\n" + properties + "\n}")
        let members = try #require(extra.statements.first?.item.as(StructDeclSyntax.self)?.memberBlock.members)
        var declaration = original
        declaration.memberBlock.members.append(contentsOf: members)
        let changed = text.replacingOccurrences(of: original.description, with: declaration.description)
        let inputs = try [(file, changed)] + files.map { ($0, try source($0)) }
        let result = Gate.check(sources: inputs)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let checked = try #require(result.declarations.first { $0.record.name == model }).model
        let exported = try checked.configured(with: configuration.formalParameters()).exported()
        return try exported.comparisonBundle(checking: Set(exported.checks.claims.keys), checkDeadlock: false)
    }

    @Test("generated refinement imports retain abstract model values in the root module and configuration")
    func retainsAbstractModelValues() throws {
        let configuration = ArrayValueMachine.Configuration(input: [])
        let initial = try #require(try ArrayValueMachine.Machine.initialMachines(configuration: configuration).first)
        #expect(initial.state.row.isEmpty)
        #expect(initial.state.choices == [.one, .two, .one])
        let first = try #require(try ArrayValueMachine.scenarios().first)
        let target = try checkedScenario(first, in: "ArrayValueFixtures.swift").tlaBundle
        try #require(target.cfg.contains("CONSTANT one = one\n"))
        try #require(target.cfg.contains("CONSTANT two = two\n"))

        let arrays = """
            @Refinement(behavior: .initialAndNext) var CollectionSafety: ArrayValueMachine {
                ArrayValueMachine(input: [], row: [], choices: [])
            }
            @Refinement(behavior: .initialAndNext) var RepeatedInputSafety: ArrayValueMachine {
                ArrayValueMachine(input: [2, 1, 2], row: [], choices: [])
            }
            @Refinement(behavior: .initialAndNext) var CollectionSafetyAgain: ArrayValueMachine {
                ArrayValueMachine(input: [], row: [], choices: [])
            }
            """
        let occupied = """
            @Refinement(behavior: .initialAndNext) var one: FairRefinementTarget {
                FairRefinementTarget(N: 1, value: value)
            }

            """ + arrays
        let settings = StutteringRefinementSource.Configuration(flag: true)
        let plain = try mapping("StutteringRefinementSource", in: fixture, configuration: settings,
            importing: ["ArrayValueFixtures.swift"], properties: arrays)
        let collision = try mapping("StutteringRefinementSource", in: fixture, configuration: settings,
            importing: ["ArrayValueFixtures.swift"], properties: occupied)
        let configured = try mapping("ConfiguredCounter", in: counter,
            configuration: ConfiguredCounter.Configuration(limit: 1, stopAtLimit: true),
            importing: [fixture, "ArrayValueFixtures.swift"], properties: occupied)
        for (bundle, symbol) in [(plain, "one"), (collision, "one_"), (configured, "one_")] {
            #expect(bundle.tla.contains("CONSTANTS \(symbol), two\n"))
            #expect(bundle.tla.contains("one <- \(symbol), two <- two"))
            #expect(bundle.tla.contains("input <- <<2, 1, 2>>"))
            #expect(bundle.imports.filter { $0.name == "ArrayValueMachine" }.count == 1)
            #expect(!bundle.imports.contains { $0.tla.contains("__SwiftTLAParameter") })
            for claim in ["CollectionSafety", "CollectionSafetyAgain", "RepeatedInputSafety"] {
                #expect(bundle.tla.split(separator: "\n").filter { $0.hasPrefix("\(claim)_target == INSTANCE ArrayValueMachine ") }.count == 1)
                #expect(bundle.tla.contains("\(claim) == \(claim)_target!Init"))
            }
            for binding in ["\(symbol) = one", "two = two"] {
                #expect(bundle.cfg.split(separator: "\n").filter { $0 == "CONSTANT \(binding)" }.count == 1)
            }
            if symbol == "one_" {
                #expect(bundle.tla.contains("one_target == INSTANCE FairRefinementTarget "))
                #expect(bundle.tla.contains("one == one_target!Init"))
            }
            #expect(!bundle.cfg.contains("CONSTANT input"))
            #expect(!bundle.cfg.contains("INVARIANT Shape\n"))
        }
    }

    @Test("safety refinement frames cover the complete abstract declaration")
    func retainsCompleteAbstractFrame() throws {
        let mapped = try mapping("StutteringRefinementSource", in: fixture,
            configuration: StutteringRefinementSource.Configuration(flag: true), importing: ["ConfiguredSequenceFixtures.swift"],
            properties: """
                @Refinement(behavior: .initialAndNext) var SequenceSafety: ConfiguredSequenceDomainMachine {
                    ConfiguredSequenceDomainMachine(members: [], lengths: [0], row: [], sorted: [])
                }
                """)
        #expect(mapped.tla.contains("members <- {}, lengths <- {0}, row <- <<>>, sorted <- <<>>"))
        #expect(mapped.tla.contains("SequenceSafety_state == <<<<>>, <<>>>>"))
        #expect(mapped.tla.contains("SequenceSafety == SequenceSafety_target!Init /\\ [][SequenceSafety_target!Next]_SequenceSafety_state"))

        let targetSource = try source("ConfiguredSequenceFixtures.swift")
        let process = """
            @Process private static func run() async throws { try await adopt() }
            @Step private mutating func adopt() { row = [7] }
            """
        let source = """
            @TLAModel struct Detailed {
                private(set) var row: [Int] = []
                \(process)
                @Refinement(behavior: .initialAndNext) var HiddenSafety: ConfiguredAlgorithmBindingMachine {
                    ConfiguredAlgorithmBindingMachine(limit: 1, row: [])
                }
            }
            """
        let hidden = try checkedModel(source: targetSource + "\n" + source, declaration: "Detailed").exported()
        let target = try #require(hidden.imports.first?.value)
        try #require(target.tla.contains("vars == <<row, position>>\n"), "The guard case must include hidden control state")
        #expect(hidden.tla.contains("row <- <<>>, position <- position"))
        #expect(hidden.tla.contains("HiddenSafety_state == <<<<>>, position>>"))
        #expect(hidden.tla.contains("HiddenSafety == HiddenSafety_target!Init /\\ [][HiddenSafety_target!Next]_HiddenSafety_state"))
        let missing = source.replacingOccurrences(of: process, with: "@Action mutating func adopt() { row = [7] }")
        let rejected = Gate.check(source: targetSource + "\n" + missing, file: "Missing.swift")
        #expect(rejected.diagnostics.contains { $0.message.contains("matching generated state") })
    }

    @Test("each shifted mapping keeps a distinct owner and dependency, sharing the target module")
    func shiftedMappings() throws {
        let run = CheckRequest<ShiftedRefinementSource.Machine>("shifted", checking: [.Safety],
            expectingViolations: [.ShiftedSafety, .RepeatedSafety])
        let initial = try #require(try run.initialMachines().first)
        var graph = try ReachabilityGraph(initialMachines: [initial], maximumStates: 2)
        let failures = try initial.refinementFailures(in: &graph)
        #expect(failures[.Safety] == nil)
        #expect(failures[.ShiftedSafety] == .initialState(initial.snapshot))
        #expect(failures[.RepeatedSafety] == .initialState(initial.snapshot))
        let bundle = try checkedScenario(run, in: fixture).tlaBundle
        #expect(bundle.tla.contains("ShiftedSafety_target == value = 0"))
        #expect(bundle.tla.contains("Safety_state == <<value>>"))
        #expect(bundle.tla.contains("ShiftedSafety_state == <<value + 1>>"))
        #expect(bundle.tla.contains("RepeatedSafety_state == <<value + 1>>"))
        #expect(bundle.tla.contains("ShiftedSafety == ShiftedSafety_target2!Init"))
        #expect(bundle.imports.filter { $0.name == "FairRefinementTarget" }.count == 1)
        guard case .compiled(_, let ownership, let dependencies) = bundle.provenance else {
            Issue.record("Generated refinement exports must retain compiled provenance")
            return
        }
        let instances = bundle.tla.split(separator: "\n").filter { $0.contains(" == INSTANCE FairRefinementTarget ") }
        #expect(instances.count == 3)
        for path in ["Safety_target", "ShiftedSafety_target2", "RepeatedSafety_target"] {
            #expect(instances.filter { $0.hasPrefix(path + " == ") }.count == 1)
            #expect(ownership.filter { $0.structuralPath == [path] }.count == 1)
            #expect(dependencies.filter { $0.structuralPath == [path] }.count == 1)
        }
    }

    @Test("generated refinement maps non-initial states and respects selected abstract fairness")
    func explicitSafetyOnlyRefinement() throws {
        let initial = try StutteringRefinementSource.Machine.initialMachines(configuration: .init(flag: true))
        var graph = try ReachabilityGraph(initialMachines: initial, maximumStates: 10)
        let machine = try #require(initial.first)
        let failures = try machine.refinementFailures(in: &graph)
        #expect(failures[.Safety] == nil)
        guard case .fairness? = failures[.Full] else {
            Issue.record("Full abstract behavior should reject perpetual stuttering")
            return
        }

        func render(_ flag: Bool) throws -> TLAModuleBundle {
            let run = CheckRequest<StutteringRefinementSource.Machine>("stutter", configuration: .init(flag: flag),
                checking: [.Safety], expectingViolations: [.Full])
            return try checkedScenario(run, in: fixture).tlaBundle
        }
        let rendered = try render(true)
        let text = try source(fixture)
        let flag = try #require(TLAStateProjection.Token(validating: "flag"))
        let config = try TLAStateProjection(validating: [.init(token: flag, value: .bool(true))])
        let linked = try CheckedGraphSpecification(result: Gate.check(source: text, file: fixture),
            declaration: "StutteringRefinementSource", validation: ("stutter", .init(value: StutteringRefinementSource.Machine._compilationIdentity)),
            settings: config).tlaBundle
        #expect(linked.root == rendered.root)
        #expect(linked.imports == rendered.imports)
        #expect(linked.provenance == rendered.provenance)
        let model = try #require(Parser.parse(source: text).statements.compactMap { $0.item.as(StructDeclSyntax.self) }
            .first { $0.name.text == "StutteringRefinementSource" })
        let missing = Gate.check(source: model.description, file: fixture)
        #expect(missing.models.isEmpty)
        #expect(missing.diagnostics.contains { $0.message.contains("`FairRefinementTarget` is not a `@TLAModel`") })
        #expect(rendered.tla.contains("Full == Full_target!Spec"))
        #expect(rendered.tla.contains("Safety_state == <<value>>"))
        #expect(rendered.tla.contains("Safety == Safety_target!Init /\\ [][Safety_target!Next]_Safety_state"))
        for instance in ["Full_target", "Safety_target"] {
            #expect(rendered.tla.split(separator: "\n").filter { $0.hasPrefix("\(instance) == INSTANCE ") }.count == 1)
        }

        let alternate = try render(false)
        let alternateInitial = try #require(try StutteringRefinementSource.Machine.initialMachines(
            configuration: .init(flag: false)).first)
        #expect(alternateInitial.state.value == 0)
        var alternateGraph = try ReachabilityGraph(initialMachines: [alternateInitial], maximumStates: 10)
        let alternateFailures = try alternateInitial.refinementFailures(in: &alternateGraph)
        #expect(alternateGraph.transitions.count == graph.transitions.count)
        #expect(alternateFailures[.Safety] == nil)
        guard case .fairness? = alternateFailures[.Full] else {
            Issue.record("The alternate configuration must retain the full-behavior fairness failure")
            return
        }
        #expect(rendered.cfg.contains("CONSTANT flag = TRUE\n"))
        #expect(alternate.cfg.contains("CONSTANT flag = FALSE\n"))
        #expect(rendered.root.tla == alternate.root.tla)
        let concreteField = try #require(ConfiguredCounter.State.fieldIdentities[\ConfiguredCounter.State.value]?.formalName)
        let nested = try mapping("ConfiguredCounter", in: counter,
            configuration: ConfiguredCounter.Configuration(limit: 1, stopAtLimit: true), importing: [fixture],
            properties: """
                @Refinement(behavior: .initialAndNext) var NestedSafety: StutteringRefinementSource {
                    StutteringRefinementSource(flag: true, value: value)
                }
                @Refinement(behavior: .initialAndNext) var AlternateNestedSafety: StutteringRefinementSource {
                    StutteringRefinementSource(flag: false, value: value)
                }
                @TLAName("__SwiftTLAParameter0_target") @Invariant var occupied: Bool { value >= 0 }
                @TLAName("__SwiftTLAParameter0") @Refinement(behavior: .initialAndNext)
                var collision: FairRefinementTarget { FairRefinementTarget(N: 1, value: value) }
                """)
        #expect(nested.imports.filter { $0.name == "StutteringRefinementSource" }.count == 1)
        #expect(nested.imports.filter { $0.name == "FairRefinementTarget" }.count == 1)
        #expect(nested.tla.contains("flag <- TRUE, value <- \(concreteField)"))
        #expect(nested.tla.contains("flag <- FALSE, value <- \(concreteField)"))
        #expect(nested.tla.contains("__SwiftTLAParameter0_target2 == INSTANCE FairRefinementTarget "))
        #expect(nested.tla.contains("__SwiftTLAParameter0 == __SwiftTLAParameter0_target2!Init"))
    }
}
