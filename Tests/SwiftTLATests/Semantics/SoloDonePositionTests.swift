import SwiftTLA
import SwiftTLAExport
import SwiftTLAMacros
import Testing
@testable import UpstreamParity

@TLAModel
struct SoloDoneWorker {
    private(set) var value = 0

    @Process private static func run() async throws {
        try await update()
    }

    @TLAName("Done") @Step private mutating func update() { value = 2 }
}

struct SoloDonePositionTests {
    @Test("An authored Done step and the terminal position have separate projected identities")
    func authoredDoneIsAStep() throws {
        typealias Machine = SoloDoneWorker.Machine
        var machine = try Machine.makeMachine()
        let token = try #require(TLAStateProjection.Token(validating: "pc"))
        let start = try machine.formalProjection(of: machine.snapshot)
        #expect(start.value(for: token) == .string("Done"))
        #expect(machine.state.value == 0)
        #expect(try machine.enabledActions() == [.update])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor) { try machine.step(.Terminating) }
        #expect(try machine.formalProjection(of: machine.snapshot) == start)

        let checked = try CheckedTurn(machine: Machine.self, in: "SoloDonePositionTests.swift")
        let model = checked.checked
        let process = try #require(model.processes.first)
        #expect(process.positions.cases.map(\.name) == ["update", "finished"])
        #expect(process.positions.cases.map(\.text) == ["Done", "finished"])
        #expect(try checked.action("update") == "Done")
        let exported = try model.exported()
        #expect(exported.tla.contains("/\\ position = \"Done\""))
        #expect(exported.tla.contains("/\\ position' = \"finished\""))
        #expect(exported.tla.contains("Terminating ==\n    /\\ position = \"finished\""))

        let resolved = try PositionProjection(model: model, names: exported.identifiers, nativeStart: { start })
        let projection = try #require(resolved)
        #expect(try projection.position("Done") == "Done")
        #expect(try projection.position("finished") == "Done_")
        #expect(throws: EvidenceFormatError.self) { try projection.position("Done_") }

        try machine.step(.update)
        #expect(machine.state.value == 2)
        #expect(try machine.enabledActions() == [.Terminating])
        let end = try machine.formalProjection(of: machine.snapshot)
        #expect(end.value(for: token) == .string("Done_"))
        let rows = [(start, "Done", "Done", 0), (end, "finished", "Done_", 2)]
        for (index, row) in rows.enumerated() {
            let (native, label, nativeLabel, value) = row
            var restored = Dictionary(uniqueKeysWithValues: native.entries.map { ($0.token.description, $0.value) })
            try projection.restore(in: &restored)
            #expect(restored == ["position": .string(label), "value": .int(value)])
            let trace = try projection.traceBindings(["position": label, "value": value], at: index)
            #expect(trace["pc"] as? String == nativeLabel)
            #expect(trace["position"] == nil)
            #expect(trace["value"] as? Int == value)
        }
        let finished = machine.snapshot
        try machine.step(.Terminating)
        #expect(machine.snapshot == finished)
    }
}
