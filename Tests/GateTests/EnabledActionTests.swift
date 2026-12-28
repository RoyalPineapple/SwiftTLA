import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct EnabledActionTests {
    @Test func aCameraHelperCanQuerySeveralActions() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let file = root.appendingPathComponent("Demo/Models/Sources/AVPipeline/CameraWorkflow.swift")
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
                    allowed = isEnabled(.action(.move(by: max + 1)))
                    max += 1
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

extension EnabledActionTests {
    @Test func renamedViewsRetainDirectAndTransitiveEnabledness() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/EnabledStateViewFixtures.swift")
        let checked = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        try #require(checked.diagnostics.isEmpty, "\(checked.diagnostics)")
        let model = try #require(checked.models.first { $0.name.swift == "EnabledStateViewFixture" })
        let action = try #require(model.actions.firstIndex { $0.name.swift == "consume" })
        let direct = try #require(model.helpers.firstIndex { $0.name.swift == "directReady" })
        let indirect = try #require(model.helpers.firstIndex { $0.name.swift == "indirectReady" })
        #expect(model.helpers[direct].isStateView && model.helpers[indirect].isStateView)
        #expect(model.helpers[direct].name.tla == "DirectEnabled")
        #expect(model.helpers[indirect].name.tla == "IndirectEnabled")
        let queries = Model.helperQueries(model.helpers)
        #expect(queries[direct] == [action])
        #expect(queries[indirect] == [action])

        let exported = try model.exported()
        let tla = exported.tla
        let consume = try #require(tla.range(of: "consume =="))
        let directView = try #require(tla.range(of: "DirectEnabled == ENABLED consume"))
        let canConsume = try #require(tla.range(of: "canConsume == ENABLED consume"))
        let canProceed = try #require(tla.range(of: "canProceed == canConsume"))
        let indirectView = try #require(tla.range(of: "IndirectEnabled == canProceed"))
        #expect(consume.lowerBound < directView.lowerBound)
        #expect(consume.lowerBound < canConsume.lowerBound)
        #expect(canConsume.lowerBound < canProceed.lowerBound)
        #expect(canProceed.lowerBound < indirectView.lowerBound)

        #expect(!exported.configuration.contains("VIEW "))
        #expect(Set(exported.checks.views.map(\.text)) == ["DirectEnabled", "IndirectEnabled"])
        for view in exported.checks.views {
            let selected = try exported.checks.selecting([], checkDeadlock: false, view: view)
            let views = selected.split(separator: "\n").filter { $0.hasPrefix("VIEW ") }.map(String.init)
            #expect(views == ["VIEW \(view.text)"])
        }
    }

    @Test func aViewSelectsTheAuthoredStepButNotItsFormalAlias() throws {
        let source = """
            @TLAModel struct ProcessView {
                private(set) var ready = false
                @Action mutating func reset() { ready = false }
                @Process private static func run() async throws { try await finish() }
                @TLAName("Finish") @Step private mutating func finish() { ready = true }
                @TLAName("Projected") @StateView var observed: Bool { isEnabled(.action(.reset)) }
            }
            """
        let control = Gate.check(source: source, file: "ProcessView.swift")
        try #require(control.diagnostics.isEmpty, "\(control.diagnostics)")
        let model = try #require(control.models.first)
        let turn = try #require(model.processes.first?.plan?.turns.first)
        #expect(turn.name == "finish" && turn.sourceLabel == "Finish")
        let exported = try model.exported()
        #expect(exported.tla.contains("Projected == ENABLED reset"))

        let selected = source.replacingOccurrences(of: ".action(.reset)", with: ".action(.finish)")
        let resolved = Gate.check(source: selected, file: "ProcessView.swift")
        try #require(resolved.diagnostics.isEmpty, "\(resolved.diagnostics)")
        let checkedModel = try #require(resolved.models.first)
        let selectedTurn = try #require(checkedModel.processes.first?.steps.first)
        #expect(checkedModel.helpers.contains { $0.isStateView && $0.value.queriedActions == [selectedTurn] })
        #expect(try checkedModel.exported().tla.contains("Projected == ENABLED Finish"))

        let label = "Finish"
        let mutant = source.replacingOccurrences(of: ".action(.reset)", with: ".action(.\(label))")
        let checked = Gate.check(source: mutant, file: "ProcessView.swift")
        #expect(checked.models.isEmpty)
        let error = try #require(checked.diagnostics.first { $0.message == "Select a generated Action case of this model." })
        #expect(String(decoding: Array(mutant.utf8)[error.span.utf8], as: UTF8.self) == ".\(label)")
    }
}
