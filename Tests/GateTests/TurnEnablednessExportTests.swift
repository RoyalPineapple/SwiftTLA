import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct TurnEnablednessExportTests {
    @Test(arguments: [Expr.EnabledProbe.acceptance, .movement])
    func carryingAQueryPreservesItsProbeAndRebindsItsArguments(_ probe: Expr.EnabledProbe) {
        let span = SourceSpan(file: "Receiver.swift", utf8: 8..<17)
        let id = ActionID(4)
        let original = Expr.enabled(id, [
            .parameter(ParameterID(0), .int, at: span), .local(LocalID(1), .int, at: span)
        ], probe: probe, at: span)
        // The enclosing copy adds a leading argument and its own locals.
        let move = Move(field: { .field($0, .int, at: $1) }, constant: { .constant($0, .int, at: $1) },
            setting: { .setting($0, .int, at: $1) }, parameter: { .parameter(ParameterID($0.index + 1), .int, at: $1) },
            local: { LocalID($0.index + 3) }, helper: { $0 })
        let projected = original.moved(move)
        let expected = Expr.enabled(id, [
            .parameter(ParameterID(1), .int, at: span), .local(LocalID(4), .int, at: span)
        ], probe: probe, at: span)
        #expect(projected == expected)
        #expect(projected.queriedActions == [id.index])
    }

    @Test func aCycleThroughAHelperAndALaterTurnIsRefused() throws {
        func probe(_ guardText: String) -> Gate.Result {
            Gate.check(source: """
                @TLAModel struct Signal {
                    private(set) var ready = true
                    var canFinish: Bool { isEnabled(.action(.finish)) }
                    @Action mutating func start() throws {
                        try #when(canFinish)
                        ready = false
                    }
                    @Process private static func run() async throws { try await finish() }
                    @Step private mutating func finish() throws {
                        try #when(\(guardText))
                        ready = false
                    }
                }
                """, file: "Signal.swift")
        }
        let accepted = probe("ready")
        try #require(accepted.diagnostics.isEmpty, "\(accepted.diagnostics)")
        let model = try #require(accepted.models.first)
        let turn = try #require(model.processes.first?.steps.first)
        let helper = try #require(model.helpers.first { $0.name.unescapedSwift == "canFinish" })
        #expect(helper.value.queriedActions == [turn])
        let cyclic = probe("isEnabled(.action(.start))")
        #expect(cyclic.models.isEmpty)
        #expect(cyclic.diagnostics.contains { $0.message == "Actions cannot ask whether each other is enabled in a cycle." })
    }

    /// At arm there is no pulse. At phase 1 the second choice moves; at
    /// phase 2 the very same choice succeeds silently. Neither changes the
    /// answer to an authored query. A silent pulse cannot hold back observe.
    static func checked(owned: Bool, expectsSilent: Bool = true) throws -> Model {
        let path = owned ? "rack.clock." : ""
        let ready = "isEnabled(.action(.pulse))"
        let allowed = expectsSilent ? "!= 0" : "== 1"
        let checks = """
            private(set) var seen = false
            @Action mutating func observe() throws {
                try #when(\(ready))
                seen = !seen
            }
            @Action mutating func clear() { seen = false }
            @Invariant var tracksSite: Bool { \(ready) == (\(path)phase \(allowed)) }
            @Reachable var observedSilent: Bool { seen && \(path)phase == 2 }
            """
        let candidate = """
            @TLAModel struct Clock {
                private(set) var phase = 0
                @Process private static func run() async throws {
                    try await arm()
                    while true { try await pulse() }
                }
                @Step private mutating func arm() { phase = 1 }
                @Step private mutating func pulse() throws {
                    let chosen = try #oneOf([false, true])
                    try #when(chosen)
                    phase = 2
                }
                \(owned ? "" : checks)
            }
            """ + (owned ? """

            @TLAModel struct Rack {
                @Owned private(set) var clock = Clock()
            }
            @TLAModel struct Panel {
                @Owned private(set) var rack = Rack()
                \(checks)
                @Invariant var ordered: Bool { rack.clock.phase >= previous.rack.clock.phase }
            }
            """ : "")
        let result = Gate.check(source: candidate, file: "Clock.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let name = owned ? "Panel" : "Clock"
        return try #require(result.models.first { $0.name.swift == name })
    }

    @Test(arguments: [false, true])
    func aNamedTurnUsesItsCheckedPCAndIncludesSilentSuccess(_ owned: Bool) throws {
        let model = try Self.checked(owned: owned)
        let observer = try #require(model.actions.first { $0.name.unescapedSwift == "observe" })
        let check = try #require(model.claims.first { $0.name.swift == "tracksSite" })
        let pulse = try #require(check.condition.queriedActions.first)
        let process = try #require(model.processes.first { $0.steps.contains(pulse) })
        #expect(process.path.count == (owned ? 2 : 0))
        #expect(process.steps.count == 2)
        #expect(process.steps.last == pulse)
        #expect(model.actions[pulse].parameters.isEmpty)
        #expect(check.condition.queriedActions == [pulse])
        let module = try model.exported()
        let name = model.actions[pulse].name
        let formal = name.tla ?? name.unescapedSwift
        #expect(module.tla.contains("ENABLED " + formal), "\(module.tla)")
        let normalized = module.tla.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if owned {
            #expect(observer.queriedActions == Set(process.steps))
            #expect(normalized.contains("ENABLED (" + formal + " /\\ ~UNCHANGED"), "\(module.tla)")
            #expect(module.configuration.contains("PROPERTY ordered"))
        } else {
            #expect(observer.queriedActions == [pulse])
            #expect(!normalized.contains("ENABLED (" + formal + " /\\ ~UNCHANGED"))
        }
    }
}

extension CheckedOutputTLCTests {
    @Test(arguments: [false, true])
    func aSilentTurnAnswersTheNamedQueryButReleasesTheOwner(_ owned: Bool) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try TurnEnablednessExportTests.checked(owned: owned)
        let (status, log, _) = try runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        let (reach, witness, _) = try runTLC(model, in: directory, reaching: "observedSilent")
        #expect(reach != 0 && witness.contains("Invariant observedSilent_unreached is violated"), "\(witness)")
        let negative = try TurnEnablednessExportTests.checked(owned: owned, expectsSilent: false)
        let (exit, fault, _) = try runTLC(negative, in: directory)
        #expect(exit != 0 && fault.contains("Invariant tracksSite is violated"), "\(fault)")
    }
}
