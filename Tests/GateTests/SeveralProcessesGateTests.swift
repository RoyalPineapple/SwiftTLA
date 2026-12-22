import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// A model may run several `@Process` functions on one state. Each keeps its own position, read as
/// `position.name`, and each step and procedure belongs to the one process that awaits it.
@Suite struct SeveralProcessesGateTests {
    static let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()

    private func commit() throws -> Model {
        let source = try String(contentsOf: Self.folder.appendingPathComponent("Models/Commit.swift"), encoding: .utf8)
        let result = Gate.check(source: source, file: "Commit.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first)
    }

    @Test func eachProcessKeepsItsOwnPosition() throws {
        let model = try commit()
        #expect(model.processes.map(\.name.swift) == ["participant", "coordinator"])
        let positions = model.processes.map { model.fields[$0.position.index].name }
        #expect(positions.map(\.swift) == ["position.participant", "position.coordinator"])
        #expect(positions.map { $0.tla ?? $0.swift } == ["position_participant", "position_coordinator"])
        #expect(model.processes.map(\.positions.name) == ["ParticipantPosition", "CoordinatorPosition"])
        #expect(model.processes[0].family != nil)
        #expect(model.processes[1].family == nil)
    }

    @Test func aClaimReadsThePositionOfTheProcessItNames() throws {
        let tla = try commit().exported().tla
        #expect(tla.contains(#"position_coordinator /= "finished""#), "\(tla)")
        #expect(tla.contains(#"position_participant["#), "\(tla)")
    }

    private func refusal(_ members: String) throws -> (message: String, place: String) {
        let source = "@TLAModel struct M {\n    private(set) var x = 0\n\(members)\n}\n"
        let result = Gate.check(source: source, file: "M.swift")
        #expect(result.models.isEmpty)
        let diagnostic = try #require(result.diagnostics.first, "nothing was refused")
        let bytes = Array(source.utf8)[diagnostic.span.utf8]
        return (diagnostic.message, String(decoding: bytes, as: UTF8.self))
    }

    @Test func aStepBelongsToOneProcess() throws {
        let refused = try refusal("""
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await a() }
            @Step private mutating func a() { x = 1 }
            """)
        #expect(refused.message == "`a` is awaited by the processes `left` and `right`. "
            + "A step or procedure belongs to one process; give each process its own.")
        #expect(refused.place == "right")
    }

    @Test func aStepNoProcessAwaitsIsStillRefusedByName() throws {
        let refused = try refusal("""
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            @Step private mutating func c() { x = 3 }
            """)
        #expect(refused.message == "No process awaits the step `c`. Await it in the @Process function or a procedure, or remove @Step.")
        #expect(refused.place == "@Step")
    }

    @Test func valuesKeptUnderTheSameNameGetSeparateStorage() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                @Process private static func left() async throws { let v = try await a(); try await b(v) }
                @Process private static func right() async throws { let v = try await c(); try await d(v) }
                @Step private mutating func a() -> Int { 1 }
                @Step private mutating func b(_ v: Int) { x = v }
                @Step private mutating func c() -> Int { 2 }
                @Step private mutating func d(_ v: Int) { x = v }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let names = model.fields.map(\.name.swift)
        #expect(names.filter { $0.hasPrefix("process.") }.count == 2, "\(names)")
        #expect(Set(names).count == names.count, "\(names)")
        _ = try model.exported()
    }

    @Test func strongFairnessCoversOnlyItsOwnProcess() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                @Fair(.strong) @Process private static func left() async throws { try await a() }
                @Process private static func right() async throws { try await b() }
                @Step private mutating func a() { x = 1 }
                @Step private mutating func b() { x = 2 }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let fairness = Dictionary(uniqueKeysWithValues: model.actions.map { ($0.name.swift, $0.fairness) })
        #expect(fairness["a"] == .strong)
        #expect(fairness["b"] == .weak)
        let tla = try model.exported().tla
        #expect(tla.contains("SF_vars(a)"), "\(tla)")
        #expect(tla.contains("WF_vars(b)"), "\(tla)")
    }
}
