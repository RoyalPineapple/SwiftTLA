@testable import CheckFixtures
@_spi(Checking) @testable import SwiftTLA
import SwiftTLACompiler
import Testing
import enum SwiftTLAGateCore.GateRule

struct MemberCopiesTests {
    private func graph(lights: Int) throws -> (states: Int, transitions: Int)? {
        let report = try CheckRequest<_CheckedSubject<ExportHub>>("hub", checking: Set(_CheckedSubject<ExportHub>.Property.allCases), deadlock: nil,
            starts: { _ in try _CheckedSubject<ExportHub>.initialMachines(copies: ["lights": lights]) })
            .checkReport(maximumStates: 1_000)
        guard case .exhausted(let graph) = report.outcome else { Issue.record("\(report)"); return nil }
        return (graph.states.count, graph.transitions.values.reduce(0) { $0 + $1.count })
    }

    /// Each id is unpaired, off or on, so n ids make 3^n states. Each id has four moves over its three values (pair,
    /// toggle on, toggle off, unpair), so n ids make 4 * n * 3^(n-1) transitions. TLC finds the same on a hand-written
    /// spec of the hub.
    @Test("Each id of the pool is unpaired, off or on: 3, 9 and 27 states")
    func counts() throws {
        let counts = try [1, 2, 3].map { try graph(lights: $0) }
        #expect(counts.map { $0?.states } == [3, 9, 27])
        #expect(counts.map { $0?.transitions } == [4, 24, 108])
    }

    @Test("A check of copies needs a bound for each copies property")
    func refusesMissingBound() {
        #expect(throws: ModelCompositionError.self) { try _CheckedSubject<ExportHub>.initialMachines() }
        #expect(throws: ModelCompositionError.self) { try _CheckedSubject<ExportHub>.initialMachines(copies: ["lamps": 2]) }
    }

    @Test("The app mints ids and the machine runs the copies")
    func runs() throws {
        var machine = try _CheckedSubject<ExportHub>(configuredWith: .init())
        let kitchen = MemberID<ExportLight>()
        let hall = MemberID<ExportLight>()
        try machine.send(.pair(id: kitchen))
        try machine.send(.pair(id: hall))
        try machine.send(.toggle(id: hall))
        #expect(try machine._systemModel().lit == 1)
        #expect(try machine._systemModel().lights[hall]?.on == true)
        #expect(try machine._systemModel().lights[kitchen]?.on == false)
        try machine.send(.toggle(id: hall))
        try machine.send(.unpair(id: hall))
        #expect(try machine._systemModel().lights.count == 1)
    }
}

struct MemberCopiesRefusalTests {
    private static func hub(_ member: String, handler: String = """
        @Outputs(of: \\Self.lights)
        private mutating func lightSaid(_ output: Light.Output, from id: MemberID<Light>) {}
        """) -> String {
        """
        import SwiftTLA
        @TLAModel
        struct Light {
            @Outputs enum Output { case switched }

            private(set) var on = false
            @Action mutating func toggle() { on = !on; outputs.switched() }
        }
        @TLAModel
        struct Hub {
            \(member)
            private(set) var lit = 0
            \(handler)
        }
        """
    }

    private func diagnostic(_ source: String) -> String? {
        do {
            _ = try CompiledModel(source: source, declarationNamed: "Hub")
            return nil
        } catch {
            return String(describing: error)
        }
    }

    @Test("Copies are a dictionary keyed by MemberID", arguments: [
        "@Owned private(set) var lights: [Light] = []",
        "@Owned private(set) var lights: [Int: Light] = [:]",
    ])
    func dictionaryOnly(member: String) {
        let message = diagnostic(Self.hub(member))
        #expect(message?.contains("[MemberID<Device>: Device] = [:]") == true, "\(message ?? "compiled")")
    }

    @Test("A linked copies handler names the door")
    func linkedCopies() {
        let message = diagnostic(Self.hub("@Linked var lights: [MemberID<Light>: Light] = [:]"))
        #expect(message?.contains("$lights") == true, "\(message ?? "compiled")")
    }

    @Test("Only the model's steps change its copies")
    func privateSet() {
        // The member is on line 11.
        #expect(targetRefusals(in: Self.hub("@Owned var lights: [MemberID<Light>: Light] = [:]"))
            == [GateRefusal(.settableState, line: 11)])
    }

    @Test("The handler of copies takes the copy's id")
    func handlerTakesID() {
        let message = diagnostic(Self.hub("@Owned private(set) var lights: [MemberID<Light>: Light] = [:]", handler: """
            @Outputs(of: \\Self.lights)
            private mutating func lightSaid(_ output: Light.Output) {}
            """))
        #expect(message?.contains("from id: MemberID<Light>") == true, "\(message ?? "compiled")")
    }
}

extension MemberCopiesTests {
    @Test("An actor accepts ids minted outside a check")
    func actorIDs() async throws {
        let actor = try await ExportHub.Actor(machine: _CheckedSubject<ExportHub>(configuredWith: .init()), handler: nil)
        let id = MemberID<ExportLight>()
        try await actor.send(.pair(id: id))
        try await actor.send(.toggle(id: id))
        let model = try await actor.model
        #expect(model.lights[id]?.on == true)
    }
}
