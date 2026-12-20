import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct TemporalShapeTests {
    private func export(_ filename: String) throws -> ExportedModule {
        let directory = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels")
        let source = try String(contentsOf: directory.appendingPathComponent(filename), encoding: .utf8)
        let result = Gate.check(source: source, file: filename)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first).exported()
    }

    @Test func initialStatesChooseTheirOwnTemporalObligation() throws {
        let module = try export("ConditionalTemporalClaims.swift")
        #expect(module.tla.contains("startsHere == IF value = 0 THEN"))
        #expect(module.tla.contains("ELSE IF value = 1 THEN"))
        #expect(module.configuration.contains("PROPERTY missesOtherInitial"))
    }

    @Test func aStepSkipsItsPredicateWhenItsSelectedValueStaysTheSame() throws {
        let module = try export("TransitionPropertyClaims.swift")
        #expect(module.tla.contains("IF value = value' THEN TRUE ELSE"))
        #expect(module.tla.contains("increases_defined =="))
        #expect(module.configuration.contains("PROPERTY increases_defined"))
        #expect(!module.configuration.contains("INVARIANT increases_defined"))
        let selected = try module.checks.selecting([TLAName("preservesMarker")!], checkDeadlock: false)
        #expect(!selected.contains("increases_defined"))
        #expect(selected.contains("PROPERTY preservesMarker"))
    }

    @Test func aStepCanReadAnOuterTemporalParameter() throws {
        let module = try export("RecurringPopulation.swift")
        #expect(module.tla.contains("EachProgress == \\A member"))
        #expect(module.tla.contains("IF value = value' THEN TRUE ELSE"))
        #expect(module.configuration.contains("PROPERTY EachProgress"))
    }

    @Test func constructingBothBranchesChecksBothForTraps() throws {
        let result = Gate.check(source: """
            @TLAModel struct BothBranches {
                private(set) var count = 0
                @Action mutating func clear() { count = 0 }
                @Temporal var safe: TemporalProperty {
                    .conditional(count == 0, then: .always(true), else: .always(1 / count > 0))
                }
            }
            """, file: "BothBranches.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("safe_defined == count /= 0"))
        #expect(module.configuration.contains("INVARIANT safe_defined"))
    }

    @Test(arguments: [
        ".conditional(0, then: .always(true), else: .always(true))",
        ".conditional(true, then: .always(true), else: false)",
        ".alwaysStep(on: count) { before in true }",
        ".alwaysStep(on: count) { before, after in before + after }"
    ])
    func invalidTemporalShapesAreRefused(_ formula: String) {
        let result = Gate.check(source: """
            @TLAModel struct BadShape {
                private(set) var count = 0
                @Action mutating func clear() { count = 0 }
                @Temporal var bad: TemporalProperty { \(formula) }
            }
            """, file: "BadShape.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }
}
