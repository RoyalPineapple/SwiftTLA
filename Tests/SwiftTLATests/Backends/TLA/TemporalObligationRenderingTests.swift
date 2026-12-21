import Foundation
import Testing
import UpstreamParity
@testable import SwiftTLA
@testable import SwiftTLACompiler

struct TemporalObligationRenderingTests {
    @Test("configured property binders serialize each member without free names or mutable domains")
    func instantiatesBindings() throws {
        let model = try compiledFixture(RecurringPopulation.self, in: "../../Sources/UpstreamParity/ValidationModels/RecurringPopulation.swift")
        let rendered = try model.render(configuration: RecurringPopulation.Configuration(members: [0, 1]))
        let obligations = try #require(rendered.temporalObligations["EachProgress"])
        #expect(obligations.count == 4)
        let (_, binder) = try memberQuantifier("EachProgress", in: rendered.tlaBundle.tla)
        for member in [0, 1] {
            let prefix = "LET \(binder) == \(member) IN "
            #expect(obligations.filter { $0.initialCondition.hasPrefix(prefix) && $0.property.hasPrefix(prefix) }.count == 2)
        }
        #expect(try rendered.temporalObligationBundles(checking: "EachProgress")?.count == 4)
        let empty = try model.render(configuration: RecurringPopulation.Configuration(members: []))
        #expect(try empty.temporalObligationBundles(checking: "EachProgress") == nil)
        #expect(empty.tlaBundle.cfg.contains("PROPERTY EachProgress"))
    }

    @Test("conditional action claims partition initial states without changing transitions or fairness")
    func partitionsInitialStates() throws {
        let model = try compiledFixture(TransitionPropertyClaims.self,
            in: "../../Sources/UpstreamParity/ValidationModels/TransitionPropertyClaims.swift")
        let rendered = try model.render(configuration: TransitionPropertyClaims.Configuration(limit: 2))
        let original = rendered.tlaBundle
        let composed = try #require(try rendered.temporalObligationBundles(checking: "composed"))
        let progress = try #require(try rendered.temporalObligationBundles(checking: "reachesLimitFromZero"))
        #expect(composed.count == 2)
        #expect(progress.count == 2)
        let stepCases = try #require(rendered.temporalObligations["composed"])
        let limitCases = try #require(rendered.temporalObligations["reachesLimitFromZero"])
        #expect(stepCases.map(\.initialCondition) == limitCases.map(\.initialCondition))
        let bundles = composed + progress
        #expect(bundles.allSatisfy { $0.tla.contains("__SwiftTLAObligationBehavior == Spec /\\ ((IF") })
        #expect(bundles.allSatisfy { $0.cfg.contains("SPECIFICATION __SwiftTLAObligationBehavior") })
        #expect(bundles.allSatisfy { $0.cfg.contains("CONSTANT limit = 2") })
        #expect(bundles.allSatisfy { !$0.cfg.contains("SYMMETRY") && $0.cfg.contains("CHECK_DEADLOCK FALSE") })
        let originalDefinitions = String(try #require(original.tla.components(separatedBy: "====").first))
        #expect(bundles.allSatisfy { $0.tla.hasPrefix(originalDefinitions) })
        #expect(composed.contains { $0.tla.contains("__SwiftTLAObligationProperty == [][") })
        #expect(composed.contains { $0.tla.contains("__SwiftTLAObligationProperty == <>") })
        #expect(progress.contains { $0.tla.contains("__SwiftTLAObligationProperty == <>") })
        #expect(progress.contains { $0.tla.contains("__SwiftTLAObligationProperty == []") })
        #expect(rendered.tlaBundle == original)
        #expect(try rendered.temporalObligationBundles(checking: "increases") == nil)
    }

    @Test("nested branch guards stay lazy and check selection retains the chosen behavior")
    func preservesNestedGuardsAndBehavior() throws {
        let scenario = try #require(ConditionalTemporalClaims.scenarios().first)
        let model = try compiledFixture(ConditionalTemporalClaims.self,
            in: "../../Sources/UpstreamParity/ValidationModels/ConditionalTemporalClaims.swift")
        let rendered = try model.render(validation: scenario)
        let original = try #require(rendered.temporalObligations["startsHere"])
        #expect(original.contains { $0.initialCondition.contains("THEN FALSE ELSE (IF") })
        let selected = try rendered.selectingChecks(ModelChecks(properties: ["startsHere"], checkDeadlock: false),
            formalPropertyNames: ["startsHere": "startsHere"], behavior: .initialAndNext)
        let bundles = try #require(try selected.temporalObligationBundles(checking: "startsHere"))
        #expect(bundles.allSatisfy { $0.tla.contains("__SwiftTLAObligationBehavior == Init /\\") })
        #expect(bundles.allSatisfy { $0.cfg.contains("INIT __SwiftTLAObligationBehavior\nNEXT Next") })
        #expect(throws: CompilationDiagnostic.self) {
            try selected.temporalObligationBundles(checking: "missesOtherInitial")
        }
    }
}
