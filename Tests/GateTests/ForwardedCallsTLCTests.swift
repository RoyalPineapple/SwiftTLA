import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

extension CheckedOutputTLCTests {
    @Test(arguments: ["DirectAliasOwner", "ForwardedAliasOwner"])
    func sharedAliasRoutesMatchTheSevenTurnSchedule(_ owner: String) throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures/LinkedAliasFixtures.swift")
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == owner }, "\(result.diagnostics)")
        let module = try model.exported()
        let direct = owner == "DirectAliasOwner"
        let caller = direct ? "buyer" : "shop.buyer"
        let process = try #require(model.processes.first { $0.name.swift == caller + ".buy" })
        try #require(process.steps.count == 3 && process.positions.cases.count == 4)
        let turns = process.steps.map { module.identifiers.orderedActions[$0].text }
        let positions = process.positions.cases.map { String(reflecting: $0.text) }
        let receive = try #require(module.identifiers.actions.first { $0.value == "$inventory.receive" }).key.text
        let reply = try #require(module.identifiers.actions.first { $0.value == "$inventory.outputs" }).key.text
        let terminal = try #require(module.identifiers.terminating).text

        let queues = model.fields.filter { $0.name.swift.hasSuffix(".inbox") || $0.name.swift.hasSuffix(".outbox") }
        #expect(Set(queues.map(\.name.swift)) == ["$inventory.inbox", "$inventory.outbox"])
        let inboxType = try #require(queues.first { $0.name.swift == "$inventory.inbox" }?.type)
        guard case .array(.enumeration(let inputs)) = inboxType,
              let request = inputs.cases.first(where: { $0.name == "reserve" }),
              case .enumeration(let routes)? = request.fields.first(where: { $0.name == "_caller" })?.type else {
            throw DirectedStoreGraphTests.FixtureError.shape
        }
        // Both logical aliases name the same owner. Each physical address still
        // identifies the exact caller path and suspension site.
        let routeNames = [caller + ".buy.0", caller + ".buy.1"]
        #expect(Set(routes.cases.map(\.name)) == Set(routeNames))
        let tags = try routeNames.map { name in try #require(routes.cases.first { $0.name == name }).text }
        #expect(tags[0] != tags[1])

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, path) = try runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        try #require(log.contains(" 8 distinct states found"), "\(log)")
        let events = try Data(contentsOf: path).split(separator: 10).map { try JSONDecoder().decode(Event.self, from: Data($0)) }
        let transitions = Event.transitions(in: events)
        let initial = events.filter { $0.type == "initial" }
        try #require(initial.count == 1)
        var state = try #require(initial.first?.state)
        let labels = [turns[0], receive, reply, turns[1], receive, reply, turns[2], terminal]
        for (index, label) in labels.enumerated() {
            let fields = Dictionary(uniqueKeysWithValues: state.bindings.map { ($0.name, $0.tla.filter { !$0.isWhitespace }) })
            #expect(Set(fields.keys) == Set(["inventory", direct ? "buyer" : "shop", "inventory_inbox", "inventory_outbox"]))
            let stock = try DirectedStoreGraphTests.record(#require(fields["inventory"]))
            let owned = try DirectedStoreGraphTests.record(#require(fields[direct ? "buyer" : "shop"]))
            let buyer = direct ? owned : try DirectedStoreGraphTests.record(#require(owned["buyer"]))
            #expect(stock["available"] == (index < 2 ? "TRUE" : "FALSE"))
            #expect(buyer["first"] == (index < 4 ? "FALSE" : "TRUE"))
            #expect(buyer["second"] == "FALSE")
            #expect(buyer["finished"] == (index == 7 ? "TRUE" : "FALSE"))
            #expect(buyer["process_waiting"] == ([1, 2, 4, 5].contains(index) ? "TRUE" : "FALSE"))
            let position = index < 3 ? 0 : index < 6 ? 1 : index == 6 ? 2 : 3
            #expect(buyer["position"] == positions[position])
            let inbox = try #require(fields["inventory_inbox"])
            let outbox = try #require(fields["inventory_outbox"])
            if [1, 4].contains(index) || [2, 5].contains(index) {
                let serving = [1, 4].contains(index)
                let site = index < 4 ? 0 : 1
                let queued = serving ? inbox : outbox
                #expect((serving ? outbox : inbox) == "<<>>")
                let message = try self.aliasEnvelope(queued, reply: !serving)
                let address = try DirectedStoreGraphTests.record(#require(message["_caller"]))
                #expect(Set(address.keys) == [tags[site]])
                let payload = try DirectedStoreGraphTests.record(#require(address[tags[site]]))
                #expect(payload == ["site": String(site), "retired": "FALSE"])
                if !serving { #expect(message["result"] == (site == 0 ? "TRUE" : "FALSE")) }
            } else {
                #expect(inbox == "<<>>" && outbox == "<<>>")
            }
            let outgoing = transitions.filter { $0.source?.value == state.value }
            try #require(outgoing.count == 1, "\(label) from \(state.value) has edges \(outgoing)")
            #expect(outgoing[0].action?.name == label)
            let target = try #require(outgoing[0].target)
            if index == 7 { #expect(target.value == state.value) }
            state = target
        }
        #expect(module.reachability.keys.contains("completed"))
        let reaching = directory.appendingPathComponent("reaching")
        try FileManager.default.createDirectory(at: reaching, withIntermediateDirectories: false)
        let (reachStatus, reachLog, _) = try runTLC(model, in: reaching, reaching: "completed")
        try #require(reachStatus != 0 && reachLog.contains("Invariant completed_unreached is violated"), "\(reachLog)")
        #expect(reachLog.contains("State 8:"))
    }

    private func aliasEnvelope(_ queue: String, reply: Bool) throws -> [String: String] {
        try #require(queue.hasPrefix("<<") && queue.hasSuffix(">>"))
        let elements = DirectedStoreGraphTests.fields(String(queue.dropFirst(2).dropLast(2)))
        try #require(elements.count == 1)
        let envelope = try DirectedStoreGraphTests.record(elements[0])
        let tag = reply ? "_return_reserve" : "reserve"
        #expect(Set(envelope.keys) == [tag])
        let message = try DirectedStoreGraphTests.record(#require(envelope[tag]))
        #expect(Set(message.keys) == Set(reply ? ["_caller", "result"] : ["_caller"]))
        return message
    }
}
