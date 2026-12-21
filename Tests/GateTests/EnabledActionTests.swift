import Foundation
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct EnabledActionTests {
    @Test func aCameraHelperCanQuerySeveralActions() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Demo/ApplePlatformDemo/Sources/AVPipeline/CameraWorkflow.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        let action = try #require(module.tla.range(of: "writerFinished("))
        let helper = try #require(module.tla.range(of: "acceptsBothWriterResults =="))
        #expect(action.lowerBound < helper.lowerBound)
        #expect(module.configuration.contains("PROPERTY finishingReturnsToLive"))
    }

    @Test func hiddenEnablednessCyclesAreRejected() {
        let result = Gate.check(source: """
            @TLAModel struct Loop {
                private(set) var ready = false
                var available: Bool { isEnabled(.action(.step)) }
                var mightRun: Bool { available }
                @Action mutating func step() { ready = mightRun }
            }
            """, file: "Loop.swift")
        #expect(result.diagnostics.contains { $0.message.contains("cycle") })
    }

    @Test func aClaimSelectsTheSwiftCaseAndUsesTheFormalActionName() throws {
        let path = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/UpstreamParity/ValidationModels/ActionReferencesModel.swift")
        let result = Gate.check(source: try String(contentsOf: path, encoding: .utf8), file: path.path)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let module = try #require(result.models.first).exported()
        #expect(module.tla.contains("THEN ENABLED Advance("))
        #expect(module.tla.contains("\\in 1..2 THEN ENABLED"))
        #expect(module.configuration.contains("INVARIANT CanAdvance"))
    }

    @Test func theActionDomainAndBodyReadTheStateBeforeTheStep() throws {
        let result = Gate.check(source: """
            @TLAModel struct LookAhead {
                private(set) var max = 1
                private(set) var allowed = false
                @Action mutating func query() {
                    max += 1
                    allowed = isEnabled(.action(.move(by: max)))
                }
                @Action mutating func move(@In(1...max) by step: Int) throws {
                    try #when(max == 1)
                    max = step
                }
                @Temporal var enabled: TemporalProperty { .always(isEnabled(.action(.query))) }
            }
            """, file: "LookAhead.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        let move = try #require(tla.range(of: "move(step) =="))
        let query = try #require(tla.range(of: "query =="))
        #expect(move.lowerBound < query.lowerBound)
        #expect(tla.contains("max + 1 \\in 1..max THEN ENABLED move(max + 1) ELSE FALSE"))
        #expect(tla.contains("ENABLED query"))
    }

    @Test(arguments: [
        ".action(.move(step: 1))", ".action(.move(by: true))", ".action(.missing)", ".action(.move)", ".action(.move(by: 1, extra: 2))"
    ])
    func aQueryMustUseTheExactActionSignature(_ selection: String) {
        let result = Gate.check(source: """
            @TLAModel struct WrongAction {
                private(set) var value = 0
                @Action mutating func move(@In(1...2) by step: Int) { value = step }
                @Invariant var possible: Bool { isEnabled(\(selection)) }
            }
            """, file: "WrongAction.swift")
        #expect(result.models.isEmpty)
        #expect(!result.diagnostics.isEmpty)
    }

    @Test func cyclicEnablednessQueriesHaveNoFirstAnswer() {
        let result = Gate.check(source: """
            @TLAModel struct Cycle {
                private(set) var allowed = false
                @Action mutating func first() { allowed = isEnabled(.action(.second)) }
                @Action mutating func second() { allowed = isEnabled(.action(.first)) }
            }
            """, file: "Cycle.swift")
        #expect(result.models.isEmpty)
        #expect(result.diagnostics.contains { $0.message.contains("cycle") })
    }
}

extension EnabledActionTests {
    @Test func enablednessCanMapAStateFieldButCannotSupplyAFixedSetting() {
        let result = Gate.check(source: """
            @TLAModel struct Target {
                let allowed: Bool
                private(set) var value = 0
                @Action mutating func add() { value += 1 }
            }
            @TLAModel struct Source {
                private(set) var count = 0
                @Action mutating func add() { count += 1 }
                @Refinement var target: Target {
                    Target(allowed: isEnabled(.action(.add)), value: count)
                }
            }
            """, file: "Mapping.swift")
        #expect(result.diagnostics.contains { $0.message.contains("must stay fixed") })
        #expect(!result.models.contains { $0.name.swift == "Source" })
    }
}
