import SwiftTLA
import SwiftTLAExport
import Testing
@testable import UpstreamParity

struct SoloDonePositionTests {
    @Test("A step labelled done stays a step, and the finished position exports as Done")
    func finishedExportsAsDone() throws {
        typealias Machine = SoloDoneWorker
        var machine = try Machine(configuredWith: .init())
        let token = try #require(TLAStateProjection.Token(validating: "position"))
        let start = try machine.formalProjection(of: machine.snapshot)
        #expect(start.value(for: token) == .string("done"))
        #expect(machine.value == 0)
        #expect(try machine.enabledActions() == [.update])
        #expect(throws: GeneratedMachineError.noMatchingSuccessor(reason: "The process has not finished")) { try machine.step(.Terminating) }
        #expect(try machine.formalProjection(of: machine.snapshot) == start)

        let checked = try CheckedTurn(machine: Machine.self, in: "DonePositionFixtures.swift")
        let model = checked.checked
        let process = try #require(model.processes.first)
        #expect(process.positions.cases.map(\.name) == ["update", "finished"])
        #expect(process.positions.cases.map(\.text) == ["done", "Done"])
        #expect(try checked.action("update") == "done")
        let exported = checked.exported
        #expect(exported.tla.contains("/\\ position = \"done\""))
        #expect(exported.tla.contains("/\\ position' = \"Done\""))
        #expect(exported.tla.contains("Terminating ==\n    /\\ position = \"Done\""))

        let resolved = try PositionProjection(model: model, names: exported.identifiers, nativeStart: { start })
        let projection = try #require(resolved)
        #expect(try projection.processes[0].position("done") == "done")
        #expect(try projection.processes[0].position("Done") == "Done")
        #expect(throws: EvidenceFormatError.self) { try projection.processes[0].position("finished") }

        try machine.step(.update)
        #expect(machine.value == 2)
        #expect(try machine.enabledActions() == [.Terminating])
        let end = try machine.formalProjection(of: machine.snapshot)
        #expect(end.value(for: token) == .string("Done"))
        let rows = [(start, "done", "done", 0), (end, "Done", "Done", 2)]
        for (index, row) in rows.enumerated() {
            let (native, label, nativeLabel, value) = row
            var restored = Dictionary(uniqueKeysWithValues: native.entries.map { ($0.token.description, $0.value) })
            try projection.restore(in: &restored)
            #expect(restored == ["position": .string(label), "value": .int(value)])
            let trace = try projection.traceBindings(["position": label, "value": value], at: index)
            #expect(Set(trace.keys) == ["position", "value"])
            #expect(trace["position"] as? String == nativeLabel)
            #expect(trace["value"] as? Int == value)
        }
        let finished = machine.snapshot
        try machine.step(.Terminating)
        #expect(machine.snapshot == finished)
    }
}
