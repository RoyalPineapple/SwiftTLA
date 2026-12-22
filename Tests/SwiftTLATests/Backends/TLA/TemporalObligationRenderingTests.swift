import Foundation
import SwiftTLAGateCore
import Testing
import TLAPlusParser
import TLAPlusSyntax
@testable import SwiftTLA
@testable import UpstreamParity

struct TemporalObligationRenderingTests {
    private let folder = "../../Sources/UpstreamParity/ValidationModels/"

    /// Read the operator actually selected by this configuration. All of a
    /// model's branches share the module, so searching the whole text is insufficient.
    private func selected(_ directive: String, in bundle: TLAModuleBundle) throws -> String {
        let prefix = directive + " "
        let lines = bundle.cfg.split(separator: "\n").filter { $0.hasPrefix(prefix) }
        try #require(lines.count == 1)
        let name = String(try #require(lines.first).dropFirst(prefix.count))
        let file = TLAPlusParser.Parser.parse(source: bundle.tla)
        try #require(!file.hasError)
        let definitions = file.module.units.compactMap { $0.as(OperatorDeclSyntax.self) }.filter { $0.definedName == name }
        try #require(definitions.count == 1)
        return try #require(definitions.first).body.trimmedDescription
    }

    @Test("configured property binders serialize each member without free names or mutable domains")
    func instantiatesBindings() throws {
        let scenarios = try RecurringPopulation.scenarios()
        let two = try #require(scenarios.first { $0.name == "Two" })
        let rendered = try checkedScenario(two, in: folder + "RecurringPopulation.swift")
        let bundles = try #require(try rendered.temporalObligationBundles(checking: "EachProgress"))
        try #require(bundles.count == 4)
        for member in [0, 1] {
            let pair = try bundles.filter { try selected("SPECIFICATION", in: $0).contains("IF value = \(member) THEN") }
            try #require(pair.count == 2)
            let properties = try pair.map { try selected("PROPERTY", in: $0) }
            #expect(properties.contains("[][IF value = value' THEN TRUE ELSE value + value' = 1 /\\ \(member) = 0]_vars"))
            #expect(properties.contains("<>(value = \(member))"))
        }
        let none = try #require(scenarios.first { $0.name == "Empty" })
        let empty = try checkedScenario(none, in: folder + "RecurringPopulation.swift")
        #expect(try empty.temporalObligationBundles(checking: "EachProgress") == nil)
        #expect(empty.tlaBundle.cfg.contains("PROPERTY EachProgress"))
    }

    @Test("conditional action claims partition initial states without changing transitions or fairness")
    func partitionsInitialStates() throws {
        let scenario = try #require(TransitionPropertyClaims.scenarios().first { $0.name == "Two" })
        let rendered = try checkedScenario(scenario, in: folder + "TransitionPropertyClaims.swift")
        let original = rendered.tlaBundle
        let composed = try #require(try rendered.temporalObligationBundles(checking: "composed"))
        let progress = try #require(try rendered.temporalObligationBundles(checking: "reachesLimitFromZero"))
        #expect(composed.count == 2)
        #expect(progress.count == 2)
        let stepCases = try composed.map { try selected("SPECIFICATION", in: $0) }
        let limitCases = try progress.map { try selected("SPECIFICATION", in: $0) }
        #expect(stepCases == limitCases)
        #expect(stepCases.allSatisfy { $0.hasPrefix("Spec /\\ ") && $0.contains("IF value.count = 0 THEN") })
        #expect(Set(stepCases).count == 2)
        let bundles = composed + progress
        #expect(bundles.allSatisfy { $0.cfg.contains("CONSTANT limit = 2") })
        #expect(bundles.allSatisfy { !$0.cfg.contains("SYMMETRY") && $0.cfg.contains("CHECK_DEADLOCK FALSE") })
        #expect(bundles.allSatisfy { $0.tla == original.tla })
        #expect(original.tla.contains("Spec == Init /\\ [][Next]_value /\\ WF_value(Next)"))
        let steps = try composed.map { try selected("PROPERTY", in: $0) }
        let limits = try progress.map { try selected("PROPERTY", in: $0) }
        #expect(steps.contains { $0.hasPrefix("[][") })
        #expect(steps.contains("<>(value.count = 1)"))
        #expect(limits == ["<>(value.count = limit)", "[]TRUE"])
        #expect(rendered.tlaBundle == original)
        #expect(try rendered.temporalObligationBundles(checking: "increases") == nil)
    }

    @Test("nested branch guards stay lazy and check selection retains the chosen behavior")
    func preservesNestedGuardsAndBehavior() throws {
        let scenario = try #require(ConditionalTemporalClaims.scenarios().first)
        let file = folder + "ConditionalTemporalClaims.swift"
        let rendered = try checkedScenario(scenario, in: file)
        let original = try #require(try rendered.temporalObligationBundles(checking: "startsHere"))
        let conditions = try original.map { try selected("SPECIFICATION", in: $0) }
        #expect(conditions.contains { $0.contains("IF value = 0 THEN FALSE ELSE IF value = 1 THEN") })

        let path = testSourceFile(file)
        let checked = try Gate.check(source: String(contentsOf: path, encoding: .utf8), file: path.path)
        let subset = try CheckedGraphSpecification(result: checked, declaration: "ConditionalTemporalClaims",
            selection: ["startsHere"], deadlock: false, behavior: .initialAndNext)
        let bundles = try #require(try subset.temporalObligationBundles(checking: "startsHere"))
        try #require(bundles.count == 3)
        let starts = try bundles.map { try selected("INIT", in: $0) }
        #expect(starts == conditions.map { $0.replacingOccurrences(of: "Spec /\\ ", with: "Init /\\ ") })
        #expect(bundles.allSatisfy { $0.cfg.contains("\nNEXT Next\n") })
        #expect(throws: EvidenceFormatError.invalidField(record: "missesOtherInitial", field: "unselected temporal property")) {
            try subset.temporalObligationBundles(checking: "missesOtherInitial")
        }
    }
}
