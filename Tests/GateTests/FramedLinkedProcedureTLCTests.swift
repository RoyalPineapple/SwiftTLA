import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test func framedLinkedProcedureResumesBeforeItsCallerFinishes() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SwiftTLATests/Frontend/FramedLinkedProcedureFixtures.swift")
        let source = try String(contentsOf: file, encoding: .utf8)
        func checked(_ input: String) throws -> Model {
            let result = Gate.check(source: input, file: file.path)
            try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
            return try #require(result.models.first { $0.name.swift == "FramedProcedureOwner" })
        }
        let model = try checked(source)
        let module = try model.exported()
        let process = try #require(model.processes.first { $0.name.swift == "client.run" })
        try #require(process.steps.count == 4 && process.positions.cases.count == 5)
        let turns = process.steps.map { module.identifiers.orderedActions[$0].text }
        let positions = process.positions.cases.map { String(reflecting: $0.text) }
        #expect(turns == process.positions.cases.dropLast().map { "client_" + $0.text })
        #expect(turns[0] == "client_begin")
        #expect(turns[3] == "client_finish")
        let receive = try #require(module.identifiers.actions.first { $0.value == "$device.receive" }).key.text
        let reply = try #require(module.identifiers.actions.first { $0.value == "$device.outputs" }).key.text
        let terminal = try #require(module.identifiers.terminating).text
        #expect(receive == "device_receive")
        #expect(reply == "device_outputs")
        #expect(module.configuration.contains("INVARIANT consistent"))
        #expect(module.configuration.contains("INVARIANT NoQueueOverfill"))
        #expect(module.configuration.contains("INVARIANT NoUnacceptedMessage"))

        let inboxType = try #require(model.fields.first { $0.name.swift == "$device.inbox" }?.type)
        guard case .array(.enumeration(let inputs)) = inboxType,
              let request = inputs.cases.first(where: { $0.name == "measure" }),
              case .enumeration(let routes)? = request.fields.first(where: { $0.name == "_caller" })?.type,
              case .record(let client) = model.fields[process.position.index].type else {
            throw DirectedStoreGraphTests.FixtureError.shape
        }
        #expect(routes.cases.map(\.name) == ["client.run.1"])
        let caller = try #require(routes.cases.first).text
        let resultField = try #require(client.fields.first { $0.type == .optional(.int) }).name
        let none = module.identifiers.none.text

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, path) = try runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        try #require(log.contains(" 7 distinct states found"), "\(log)")
        let events = try Data(contentsOf: path).split(separator: 10).map { try JSONDecoder().decode(Event.self, from: Data($0)) }
        let transitions = Event.transitions(in: events)
        let initial = events.filter { $0.type == "initial" }
        try #require(initial.count == 1)
        var state = try #require(initial.first?.state)
        let labels = [turns[0], turns[1], receive, reply, turns[2], turns[3], terminal]
        #expect(transitions.count == labels.count)
        let positionIndices = [0, 1, 1, 1, 2, 3, 4]
        let values = [0, 1, 1, 1, 1, 6, 6]
        for (index, label) in labels.enumerated() {
            let fields = Dictionary(uniqueKeysWithValues: state.bindings.map { ($0.name, $0.tla.filter { !$0.isWhitespace }) })
            #expect(Set(fields.keys) == ["device", "client", "device_inbox", "device_outbox"])
            let device = try DirectedStoreGraphTests.record(#require(fields["device"]))
            let client = try DirectedStoreGraphTests.record(#require(fields["client"]))
            #expect(device == ["consumed": index < 3 ? "0" : "3"])
            #expect(client == [
                "position": positions[positionIndices[index]],
                "process_waiting": [2, 3].contains(index) ? "TRUE" : "FALSE",
                resultField: index < 4 ? none : "6",
                "value": String(values[index]),
                "finished": index == 6 ? "TRUE" : "FALSE"
            ])
            let inbox = try #require(fields["device_inbox"])
            let outbox = try #require(fields["device_outbox"])
            if index == 2 || index == 3 {
                let serving = index == 2
                #expect((serving ? outbox : inbox) == "<<>>")
                let queue = serving ? inbox : outbox
                try #require(queue.hasPrefix("<<") && queue.hasSuffix(">>"))
                let envelope = try DirectedStoreGraphTests.record(String(queue.dropFirst(2).dropLast(2)))
                let tag = serving ? "measure" : "_return_measure"
                #expect(Set(envelope.keys) == [tag])
                let message = try DirectedStoreGraphTests.record(#require(envelope[tag]))
                let argument = serving ? "sample" : "result"
                #expect(Set(message.keys) == [argument, "_caller"])
                #expect(message[argument] == (serving ? "3" : "6"))
                let address = try DirectedStoreGraphTests.record(#require(message["_caller"]))
                #expect(Set(address.keys) == [caller])
                let payload = try DirectedStoreGraphTests.record(#require(address[caller]))
                #expect(payload == ["site": "1", "retired": "FALSE"])
            } else {
                #expect(inbox == "<<>>" && outbox == "<<>>")
            }
            let outgoing = transitions.filter { $0.source?.value == state.value }
            try #require(outgoing.count == 1, "\(label) from \(state.value) has edges \(outgoing)")
            #expect(outgoing[0].action?.name == label)
            let target = try #require(outgoing[0].target)
            if label == terminal { #expect(target.value == state.value) }
            state = target
        }

        let reaching = directory.appendingPathComponent("reaching")
        try FileManager.default.createDirectory(at: reaching, withIntermediateDirectories: false)
        let (reachStatus, reachLog, _) = try runTLC(model, in: reaching, reaching: "complete")
        try #require(reachStatus != 0 && reachLog.contains("Invariant complete_unreached is violated"), "\(reachLog)")
        #expect(reachLog.contains("State 7:"))

        let changed = source.replacingOccurrences(of: "return sample * 2", with: "return sample * 3")
        try #require(changed != source)
        let mutation = directory.appendingPathComponent("changed")
        try FileManager.default.createDirectory(at: mutation, withIntermediateDirectories: false)
        let (mutantStatus, mutantLog, _) = try runTLC(checked(changed), in: mutation)
        #expect(mutantStatus != 0 && mutantLog.contains("Invariant consistent is violated"), "\(mutantLog)")
    }
}
