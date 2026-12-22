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
        #expect(tla.contains(#"position_coordinator /= "Done""#), "\(tla)")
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
        #expect(refused.message == "`a` is awaited by both `left` and `right`. A step belongs to one process: declare "
            + "a separate step for `right`, and share the code through a private helper.")
        #expect(refused.place == "await a()")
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

    @Test func aProcedureBelongsToOneProcess() throws {
        let refused = try refusal("""
            @Process private static func left() async throws { try await p() }
            @Process private static func right() async throws { try await p() }
            private func p() async throws { try await a() }
            @Step private mutating func a() { x = 1 }
            """)
        #expect(refused.message == "The procedure `p` is awaited by both `left` and `right`. A procedure belongs to one "
            + "process: give `right` its own procedure, and share the code through a private helper.")
        #expect(refused.place == "await p()")
    }

    @Test func twoProcessesCannotShareAName() throws {
        let refused = try refusal("""
            static let ids: Set<Int> = [0, 1]
            @Process private static func left() async throws { try await a() }
            @Process private static func left(@In(ids) id: Int) async throws { try await b(id) }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b(_ id: Int) { x = id }
            """)
        #expect(refused.message == "Two processes are named `left`. Give each its own name: claims read `position.left`.")
    }

    @Test func positionTypesMayNotMeet() throws {
        let clash = try refusal("""
            @Process private static func worker() async throws { try await a() }
            @Process private static func Worker() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            """)
        #expect(clash.message == "`worker` and `Worker` would both have a position type named `WorkerPosition`. "
            + "Rename one of the processes.")
        let taken = try refusal("""
            enum LeftPosition { case a }
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            """)
        #expect(taken.message == "`LeftPosition` is the type of `position.left`. Rename this type.")
    }

    @Test func aPositionNeedsAFormalNameOfItsOwn() throws {
        let renamed = try refusal("""
            @TLAName("P") @Process private static func left() async throws { try await a() }
            @TLAName("P") @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            """)
        #expect(renamed.message == "`position_P` is the formal name of `position.right`, and of another process's position. "
            + "Give this process another @TLAName, or rename the other.")
        #expect(renamed.place == "right")
        let property = try refusal("""
            private(set) var position_left = 0
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            """)
        #expect(property.message == "`position_left` is the formal name of `position.left`, and of `position_left`. "
            + "Give this process another @TLAName, or rename the other.")
    }

    @Test func aClaimNamesTheProcessWhosePositionItReads() throws {
        let processes = """
            @Process private static func left() async throws { try await a() }
            @Process private static func right() async throws { try await b() }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            """
        let bare = try refusal(processes + "\n@Invariant var done: Bool { position == .finished }")
        #expect(bare.message == "This model has several processes. Read the position of one of them: "
            + "`position.left`, `position.right`.")
        let typo = try refusal(processes + "\n@Invariant var done: Bool { position.lefft == .finished }")
        #expect(typo.message == "This model has no process named `lefft`. Read one of `position.left`, `position.right`.")
    }

    @Test func aProcedureThatReturnsToItsCallerNeedsTheOnlyProcess() throws {
        let refused = try refusal("""
            @Process private static func left() async throws {
                try await a()
                try await p()
                try await b()
            }
            @Process private static func right() async throws { try await e() }
            private func p() async throws {
                try await c()
                try await d()
            }
            @Step private mutating func a() { x = 1 }
            @Step private mutating func b() { x = 2 }
            @Step private mutating func c() { x = 3 }
            @Step private mutating func d() { x = 4 }
            @Step private mutating func e() { x = 5 }
            """)
        #expect(refused.message.hasPrefix("A model with several processes can't call the procedure `p` yet"), "\(refused.message)")
    }

    @Test func twoInstanceProcessesKeepTheirRegionsApart() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                private(set) var y = 0
                @Process private mutating func left() async throws { x = 1 }
                @Process private mutating func right() async throws { y = 1 }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let model = try #require(result.models.first)
        let steps = model.processes.flatMap { $0.steps.map { model.actions[$0].name.swift } }
        #expect(steps.count == 2)
        #expect(Set(steps).count == 2, "\(steps)")
    }

    @Test func aRenamedProcessExportsItsPositionUnderItsFormalName() throws {
        let source = """
            @TLAModel struct M {
                private(set) var x = 0
                @TLAName("Coord") @Process private static func coordinator() async throws { try await a() }
                @Process private static func other() async throws { try await b() }
                @Step private mutating func a() { x = 1 }
                @Step private mutating func b() { x = 2 }
                @Reachable var coordinatorDone: Bool { position.coordinator == .finished }
            }
            """
        let result = Gate.check(source: source, file: "M.swift")
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        let tla = try #require(result.models.first).exported().tla
        #expect(tla.contains("VARIABLES x, position_Coord, position_other"), "\(tla)")
        #expect(tla.contains(#"position_Coord = "Done""#), "\(tla)")
    }
}
