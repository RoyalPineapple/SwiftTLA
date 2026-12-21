import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

/// The two independent four-event chains share a FIFO inbox and outbox.
/// The fixture enumerates the resulting partial order, with the initial
/// enqueue determining the first recipient. No caller business field may
/// change on delivery; the next process turn commits the entire answer.
struct DirectedStoreGraphTests {
    static let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TestingTests/DirectedCallsFixtures.swift")

    static func store(mutating mutate: (String) -> String = { $0 }) throws -> Model {
        let source = try String(contentsOf: Self.source, encoding: .utf8)
        let result = Gate.check(source: mutate(source), file: Self.source.path)
        return try #require(result.models.first { $0.name.swift == "Store" }, "\(result.diagnostics)")
    }

    /// In this fixture, the only values inside the records are Booleans,
    /// positions, results and the two tagged directed message records.
    /// Split at top-level commas while retaining nested records unchanged.
    static func fields(_ text: String) -> [String] {
        var depth = 0
        var start = text.startIndex
        var parts: [String] = []
        for index in text.indices {
            switch text[index] {
            case "[": depth += 1
            case "]": depth -= 1
            case "," where depth == 0:
                parts.append(String(text[start..<index]))
                start = text.index(after: index)
            default: break
            }
        }
        if start < text.endIndex { parts.append(String(text[start...])) }
        return parts
    }

    static func record(_ text: String) throws -> [String: String] {
        try #require(text.first == "[" && text.last == "]", "\(text)")
        return try Dictionary(uniqueKeysWithValues: fields(String(text.dropFirst().dropLast())).map { part in
            let delimiter = try #require(part.range(of: "|->"))
            return (String(part[..<delimiter.lowerBound]), String(part[delimiter.upperBound...]))
        })
    }

    struct Client {
        let role: String
        let operation: String
        let businessField: String
        let resultField: String
        let positions: [String]
        let send: String
        let resume: String
        let address: String

        init(role: String, operation: String, businessField: String, model: Model, exported: ExportedModule) throws {
            self.role = role
            self.operation = operation
            self.businessField = businessField
            let process = try #require(model.processes.first { $0.name.swift.hasPrefix(role + ".") })
            try #require(process.steps.count == 2)
            positions = process.positions.cases.map { "\"" + $0.text + "\"" }
            send = exported.identifiers.orderedActions[process.steps[0]].text
            resume = exported.identifiers.orderedActions[process.steps[1]].text
            guard case .record(let state) = model.fields[process.position.index].type else {
                throw FixtureError.shape
            }
            resultField = try #require(state.fields.first { $0.type == .optional(.bool) }).name
            let inbox = try #require(model.fields.first { $0.name.swift == "$inventory.inbox" })
            guard case .array(.enumeration(let inputs)) = inbox.type,
                  let request = inputs.cases.first(where: { $0.name == operation }),
                  case .enumeration(let routes)? = request.fields.first(where: { $0.name == "_caller" })?.type else {
                throw FixtureError.shape
            }
            address = try #require(routes.cases.first { $0.name.hasPrefix(role + ".") }).text
        }
    }

    enum FixtureError: Error { case shape }

    struct Message {
        let operation: String
        let caller: String
        let result: Bool?
    }

    struct Projected {
        let first: String
        let reserve: Int
        let remove: Int
        var phases: [Int] { [reserve, remove] }
        var text: String { "first=\(first),reserve=\(reserve),remove=\(remove)" }
    }

    struct Projector {
        let clients: [Client]
        let receive: String
        let answer: String
        let terminating: String?

        init(_ model: Model) throws {
            let module = try model.exported()
            clients = try [("checkout", "reserve", "reserved"), ("warehouse", "remove", "removed")].map { role, operation, field in
                try Client(role: role, operation: operation, businessField: field, model: model, exported: module)
            }
            receive = try #require(module.identifiers.actions.first { $0.value == "$inventory.receive" }).key.text
            answer = try #require(module.identifiers.actions.first { $0.value == "$inventory.outputs" }).key.text
            terminating = module.identifiers.terminating?.text
        }

        func readQueue(_ value: String, replies: Bool) throws -> [Message] {
            try #require(value.hasPrefix("<<") && value.hasSuffix(">>"), "\(value)")
            return try fields(String(value.dropFirst(2).dropLast(2))).map { entry in
                let envelope = try record(entry)
                try #require(envelope.count == 1)
                let (tag, body) = try #require(envelope.first)
                let operation = replies ? String(tag.dropFirst("_return_".count)) : tag
                try #require(!replies || tag.hasPrefix("_return_"))
                let client = try #require(clients.first { $0.operation == operation })
                let payload = try record(body)
                let address = try record(#require(payload["_caller"]))
                try #require(address.count == 1)
                let (caller, identity) = try #require(address.first)
                #expect(caller == client.address, "\(operation) sent to \(caller), expected \(client.address)")
                let site = try record(identity)
                #expect(site["site"] == "0")
                #expect(site["retired"] == "FALSE")
                let result: String?
                if replies {
                    let answer = try #require(payload["result"])
                    result = answer
                } else {
                    result = nil
                }
                if let result { try #require(result == "TRUE" || result == "FALSE") }
                return Message(operation: operation, caller: caller, result: result.map { $0 == "TRUE" })
            }
        }

        func project(_ state: String) throws -> Projected {
            // Top-level variable values may contain commas in either physical queue.
            var bindings: [String: String] = [:]
            let names = ["checkout", "warehouse", "inventory", "inventory_inbox", "inventory_outbox"]
            let starts = try names.map { name in (name, try #require(state.range(of: name + "="))) }
                .sorted { $0.1.lowerBound < $1.1.lowerBound }
            for (index, binding) in starts.enumerated() {
                let end = index == starts.count - 1 ? state.endIndex : state.index(before: starts[index + 1].1.lowerBound)
                bindings[binding.0] = String(state[binding.1.upperBound..<end])
            }
            let inbox = try readQueue(#require(bindings["inventory_inbox"]), replies: false)
            let outbox = try readQueue(#require(bindings["inventory_outbox"]), replies: true)
            let inventory = try record(#require(bindings["inventory"]))
            var phases: [Int] = []
            var positive: [String] = []
            for client in clients {
                let state = try record(#require(bindings[client.role]))
                let answered = state["answered"] == "TRUE"
                let result = state[client.resultField]
                let business = try #require(state[client.businessField])
                let position = try #require(state["position"])
                let request = inbox.first { $0.operation == client.operation }
                let reply = outbox.first { $0.operation == client.operation }
                let phase: Int
                if answered {
                    phase = 4
                    if business == "TRUE" { positive.append(client.operation) }
                } else if let reply {
                    phase = 2
                    if reply.result == true { positive.append(client.operation) }
                } else if request != nil {
                    phase = 1
                } else if position == client.positions[1] {
                    phase = 3
                    try #require(result == "TRUE" || result == "FALSE")
                    if result == "TRUE" { positive.append(client.operation) }
                } else {
                    phase = 0
                }
                #expect(answered || business == "FALSE", "business write before resume: \(state)")
                #expect(state["process_waiting"] == ([1, 2].contains(phase) ? "TRUE" : "FALSE"))
                #expect(position == client.positions[phase <= 2 ? 0 : phase - 2])
                #expect((phase == 1) == (request != nil))
                #expect((phase == 2) == (reply != nil))
                phases.append(phase)
            }
            let anyService = phases.contains { $0 >= 2 }
            #expect(inventory["available"] == (anyService ? "FALSE" : "TRUE"))
            #expect(positive.count == (anyService ? 1 : 0))
            let first = positive.first ?? inbox.first?.operation ?? "none"
            let ordered = clients.sorted { $0.operation == first && $1.operation != first }
            let byOperation = Dictionary(uniqueKeysWithValues: zip(clients.map(\.operation), phases))
            #expect(inbox.map(\.operation) == ordered.filter { byOperation[$0.operation] == 1 }.map(\.operation))
            #expect(outbox.map(\.operation) == ordered.filter { byOperation[$0.operation] == 2 }.map(\.operation))
            return Projected(first: first, reserve: phases[0], remove: phases[1])
        }

        func edge(_ source: Projected, _ target: Projected, action: String) throws -> String? {
            if action == terminating {
                #expect(source.text == target.text && source.phases == [4, 4])
                return nil
            }
            let changed = clients.indices.filter { source.phases[$0] != target.phases[$0] }
            let index = try #require(changed.first)
            try #require(changed.count == 1 && target.phases[index] == source.phases[index] + 1)
            let client = clients[index]
            let phase = source.phases[index]
            let expected = [client.send, receive, answer, client.resume][phase]
            #expect(action == expected, "the labeled edge \(source.text) to \(target.text)")
            let kind = ["enqueue", "serve", "return", "resume"][phase]
            return "\(source.text) -\(kind).\(client.operation)-> \(target.text)"
        }
    }
}

extension CheckedOutputTLCTests {
    @Test func directedStoreMatchesIndependentPartialOrder() throws {
        let model = try DirectedStoreGraphTests.store()
        let projector = try DirectedStoreGraphTests.Projector(model)
        let actual = try graph(model, count: 31)
        var projected: Set<String> = []
        for line in actual {
            if let delimiter = line.range(of: " -"), let arrow = line.range(of: "-> ", range: delimiter.upperBound..<line.endIndex) {
                let source = try projector.project(String(line[..<delimiter.lowerBound]))
                let action = String(line[delimiter.upperBound..<arrow.lowerBound])
                let target = try projector.project(String(line[arrow.upperBound...]))
                if let edge = try projector.edge(source, target, action: action) { projected.insert(edge) }
            } else {
                projected.insert(try projector.project(line).text)
            }
        }
        #expect(try projected == composed("DirectedStore", projected))
    }

    @Test(arguments: ["return", "refuse"])
    func directedStoreMutations(_ mutation: String) throws {
        let model = try DirectedStoreGraphTests.store { source in
            switch mutation {
            case "return": source.replacingOccurrences(of: "return accepted", with: "return true")
            default: source.replacingOccurrences(of: "let accepted = available", with: "try #when(available)\n        let accepted = available")
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, output, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        #expect(output.contains(mutation == "return" ? "Invariant noDoubleAllocation is violated" : "Invariant NoUnacceptedMessage is violated"),
            "\(output)")
    }
}
