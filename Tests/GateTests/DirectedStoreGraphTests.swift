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
        .appendingPathComponent("CheckFixtures/DirectedCallsFixtures.swift")

    enum Variant: String, CaseIterable, Sendable {
        case store = "Store"
        case mixed = "MixedStore"
        case counters = "TwoCounters"

        var callers: [(role: String, operation: String, businessField: String)] {
            switch self {
            case .store, .mixed: [("checkout", "reserve", "reserved"), ("warehouse", "remove", "removed")]
            case .counters: [("first", "reserve", "reserved"), ("second", "reserve", "reserved")]
            }
        }

        var fixture: String { self == .counters ? "DirectedTwoCounters" : "DirectedStore" }
        var doubleAllocation: String { self == .counters ? "oneWinner" : "noDoubleAllocation" }
    }

    static func read(_ variant: Variant, mutating mutate: (String) -> String = { $0 }) throws -> Model {
        let source = try String(contentsOf: Self.source, encoding: .utf8)
        let result = Gate.check(source: mutate(source), file: Self.source.path)
        return try #require(result.models.first { $0.name.swift == variant.rawValue }, "\(result.diagnostics)")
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
        let caller: String
        let result: Bool?
    }

    struct Projected: Equatable {
        let first: String?
        let phases: [Int]
    }

    struct Projector {
        let variant: Variant
        let clients: [Client]
        let receive: String
        let answer: String
        let terminating: String
        let none: String

        init(_ model: Model, variant: Variant) throws {
            self.variant = variant
            let module = try model.exported()
            clients = try variant.callers.map { role, operation, field in
                try Client(role: role, operation: operation, businessField: field, model: model, exported: module)
            }
            try #require(Set(clients.map(\.address)).count == clients.count)
            receive = try #require(module.identifiers.actions.first { $0.value == "$inventory.receive" }).key.text
            answer = try #require(module.identifiers.actions.first { $0.value == "$inventory.outputs" }).key.text
            terminating = try #require(module.identifiers.terminating).text
            none = module.identifiers.none.text

            // TLC must check the actual progress claim under the two process
            // promises and the promises to dequeue each physical wire.
            #expect(module.configuration.contains("PROPERTY completed\n"))
            #expect(module.tla.contains("completed == <>") || module.tla.contains("completed ==\n    <>"))
            #expect(module.tla.contains("WF_vars(\(receive))"))
            #expect(module.tla.contains("WF_vars(\(answer))"))
            for client in clients {
                #expect(module.tla.contains("WF_vars(\(client.send) \\/ \(client.resume))"), "fair turns of \(client.role)")
            }
        }

        func key(_ role: String) throws -> String {
            if variant == .counters { return role }
            return try #require(clients.first { $0.role == role }).operation
        }

        func text(_ state: Projected) throws -> String {
            let winner = try state.first.map(key) ?? "none"
            if variant == .counters { return "winner=\(winner),first=\(state.phases[0]),second=\(state.phases[1])" }
            return "first=\(winner),reserve=\(state.phases[0]),remove=\(state.phases[1])"
        }

        func readQueue(_ value: String, replies: Bool) throws -> [Message] {
            try #require(value.hasPrefix("<<") && value.hasSuffix(">>"), "\(value)")
            return try fields(String(value.dropFirst(2).dropLast(2))).map { entry in
                let envelope = try record(entry)
                try #require(envelope.count == 1)
                let (tag, body) = try #require(envelope.first)
                let operation = replies ? String(tag.dropFirst("_return_".count)) : tag
                try #require(!replies || tag.hasPrefix("_return_"))
                let payload = try record(body)
                #expect(Set(payload.keys) == Set(replies ? ["_caller", "result"] : ["_caller"]))
                let address = try record(#require(payload["_caller"]))
                try #require(address.count == 1)
                let (caller, identity) = try #require(address.first)
                let client = try #require(clients.first { $0.address == caller })
                #expect(client.operation == operation, "\(operation) sent to \(client.role), expected \(client.operation)")
                let site = try record(identity)
                #expect(Set(site.keys) == ["site", "retired"])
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
                return Message(caller: client.role, result: result.map { $0 == "TRUE" })
            }
        }

        func project(_ state: String) throws -> Projected {
            // Top-level variable values may contain commas in either physical queue.
            var bindings: [String: String] = [:]
            let names = clients.map(\.role) + ["inventory", "inventory_inbox", "inventory_outbox"]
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
                let request = inbox.first { $0.caller == client.role }
                let reply = outbox.first { $0.caller == client.role }
                let phase: Int
                if answered {
                    phase = 4
                    if business == "TRUE" { positive.append(client.role) }
                } else if let reply {
                    phase = 2
                    if reply.result == true { positive.append(client.role) }
                } else if request != nil {
                    phase = 1
                } else if position == client.positions[1] {
                    phase = 3
                    try #require(result == "TRUE" || result == "FALSE")
                    if result == "TRUE" { positive.append(client.role) }
                } else {
                    phase = 0
                }
                #expect(answered || business == "FALSE", "business write before resume: \(state)")
                if phase <= 2 { #expect(result == none, "the result is absent before delivery: \(state)") }
                if phase == 4 { #expect(result == business, "the business write consumed the delivered result: \(state)") }
                #expect(state["process_waiting"] == ([1, 2].contains(phase) ? "TRUE" : "FALSE"))
                #expect(position == client.positions[phase <= 2 ? 0 : phase - 2])
                #expect((phase == 1) == (request != nil))
                #expect((phase == 2) == (reply != nil))
                phases.append(phase)
            }
            let anyService = phases.contains { $0 >= 2 }
            #expect(inventory["available"] == (anyService ? "FALSE" : "TRUE"))
            #expect(positive.count == (anyService ? 1 : 0))
            let first = positive.first ?? inbox.first?.caller
            let ordered = clients.sorted { $0.role == first && $1.role != first }
            let byRole = Dictionary(uniqueKeysWithValues: zip(clients.map(\.role), phases))
            #expect(inbox.map(\.caller) == ordered.filter { byRole[$0.role] == 1 }.map(\.role))
            #expect(outbox.map(\.caller) == ordered.filter { byRole[$0.role] == 2 }.map(\.role))
            return Projected(first: first, phases: phases)
        }

        func edge(_ source: Projected, _ target: Projected, action: String) throws -> String? {
            if action == terminating {
                #expect(source == target && source.phases == [4, 4])
                return nil
            }
            let changed = clients.indices.filter { source.phases[$0] != target.phases[$0] }
            let index = try #require(changed.first)
            try #require(changed.count == 1 && target.phases[index] == source.phases[index] + 1)
            let client = clients[index]
            let phase = source.phases[index]
            let expected = [client.send, receive, answer, client.resume][phase]
            let from = try text(source)
            let to = try text(target)
            #expect(action == expected, "the labeled edge \(from) to \(to)")
            let kind = ["enqueue", "serve", "return", "resume"][phase]
            let role = variant == .counters ? "." + client.role : ""
            return "\(from) -\(kind).\(client.operation)\(role)-> \(to)"
        }
    }
}

extension CheckedOutputTLCTests {
    @Test(arguments: DirectedStoreGraphTests.Variant.allCases)
    func directedStoreMatchesIndependentPartialOrder(_ variant: DirectedStoreGraphTests.Variant) throws {
        let model = try DirectedStoreGraphTests.read(variant)
        let projector = try DirectedStoreGraphTests.Projector(model, variant: variant)
        let actual = try graph(model, count: 31)
        var projected: Set<String> = []
        for line in actual {
            if let delimiter = line.range(of: " -"), let arrow = line.range(of: "-> ", range: delimiter.upperBound..<line.endIndex) {
                let source = try projector.project(String(line[..<delimiter.lowerBound]))
                let action = String(line[delimiter.upperBound..<arrow.lowerBound])
                let target = try projector.project(String(line[arrow.upperBound...]))
                if let edge = try projector.edge(source, target, action: action) { projected.insert(edge) }
            } else {
                projected.insert(try projector.text(projector.project(line)))
            }
        }
        #expect(projected.count == 45)
        #expect(try projected == composed(variant.fixture, projected))
    }

    @Test(arguments: DirectedStoreGraphTests.Variant.allCases, ["return", "refuse"])
    func directedStoreMutations(_ variant: DirectedStoreGraphTests.Variant, _ mutation: String) throws {
        let model = try DirectedStoreGraphTests.read(variant) { source in
            switch mutation {
            case "return":
                source.replacingOccurrences(of: "        let accepted = available\n", with: "")
                    .replacingOccurrences(of: "return accepted", with: "return true")
            default:
                source.replacingOccurrences(of: "func reserve() -> Bool", with: "func reserve() throws -> Bool")
                    .replacingOccurrences(of: "func remove() -> Bool", with: "func remove() throws -> Bool")
                    .replacingOccurrences(of: "let accepted = available", with: "try #when(available)\n        let accepted = available")
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, output, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        let expected = mutation == "return" ? variant.doubleAllocation : "NoUnacceptedMessage"
        #expect(output.contains("Invariant \(expected) is violated"), "\(output)")
    }
}

extension CheckedOutputTLCTests {
    @Test(arguments: DirectedStoreGraphTests.Variant.allCases)
    func bothInventoryWinnersHaveSeparateCompletedWitnesses(_ variant: DirectedStoreGraphTests.Variant) throws {
        let model = try DirectedStoreGraphTests.read(variant)
        let module = try model.exported()
        let goals = variant.callers.map { $0.role + "Wins" }
        try #require(Set(module.reachability.keys) == Set(goals))
        for (index, goal) in goals.enumerated() {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: directory) }
            let (status, output, _) = try runTLC(model, in: directory, reaching: goal)
            try #require(status != 0 && output.contains("Invariant \(goal)_unreached is violated"), "\(output)")
            // Eight committed turns after the start. Read the actual caller records
            // from the last state, independently of the generated reach predicate.
            let last = try #require(output.range(of: "State 9:"))
            let trace = output[last.upperBound...].filter { !$0.isWhitespace }
            for (client, caller) in variant.callers.enumerated() {
                let prefix = try #require(trace.range(of: caller.role + "=["))
                let record = trace[prefix.upperBound...].prefix { $0 != "]" }
                #expect(record.contains("answered|->TRUE"))
                #expect(record.contains(caller.businessField + "|->" + (client == index ? "TRUE" : "FALSE")))
            }
        }
    }
}

extension CheckedOutputTLCTests {
    @Test(arguments: [3, 0])
    func oneOutboxCarriesEachEventBeforeItsDirectedReply(_ factor: Int) throws {
        let file = DirectedStoreGraphTests.source
        let result = Gate.check(source: try String(contentsOf: file, encoding: .utf8), file: file.path)
        let model = try #require(result.models.first { $0.name.swift == "MeterOwner" }, "\(result.diagnostics)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, path) = try runTLC(model, in: directory, constants: ["factor": factor])
        try #require(status == 0, "\(log)")
        try #require(log.contains(" 10 distinct states found"), "\(log)")
        let events = try Data(contentsOf: path).split(separator: 10).map { try JSONDecoder().decode(Event.self, from: Data($0)) }
        let transitions = Event.transitions(in: events)
        var state = try #require(events.first { $0.type == "initial" }?.state)
        let module = try model.exported()
        let process = try #require(model.processes.first { $0.name.swift.hasPrefix("client.") })
        let turns = process.steps.map { module.identifiers.orderedActions[$0].text }
        try #require(turns.count == 3)
        let first = 2 * factor
        let second = (factor == 3 ? 3 : 4) * factor
        let labels = [turns[0], "service_receive", "receive", "receive", turns[1],
                      "service_receive", "receive", "receive", turns[2], "Terminating"]
        for (index, label) in labels.enumerated() {
            let fields = Dictionary(uniqueKeysWithValues: state.bindings.map { ($0.name, $0.tla.filter { !$0.isWhitespace }) })
            let client = try DirectedStoreGraphTests.record(#require(fields["client"]))
            let inbox = try #require(fields["service_inbox"])
            let outbox = try #require(fields["service_outbox"])
            let queue = DirectedStoreGraphTests.fields(String(outbox.dropFirst(2).dropLast(2)))
            #expect(fields["events"] == (index < 3 ? "0" : index < 7 ? "1" : "2"))
            #expect(fields["sum"] == String(index < 3 ? 0 : index < 7 ? first : first + second))
            #expect(client["firstReceived"] == (index >= 5 ? "TRUE" : "FALSE"))
            #expect(client["first"] == String(index >= 5 ? first : 0))
            #expect(client["secondReceived"] == (index == 9 ? "TRUE" : "FALSE"))
            #expect(client["finished"] == (index == 9 ? "TRUE" : "FALSE"))
            #expect(client["second"] == String(index == 9 ? second : 0))
            let site = index < 5 ? 0 : 1
            if index == 1 || index == 5 {
                let sample = index == 1 ? 2 : factor == 3 ? 3 : 4
                #expect(inbox.contains("sample|->\(sample)"))
                #expect(inbox.contains("site|->\(site)"))
            } else {
                #expect(inbox == "<<>>")
            }
            if [2, 3, 6, 7].contains(index) {
                let value = index < 5 ? first : second
                if index == 2 || index == 6 {
                    #expect(queue.first == "[measured|->[value|->\(value)]]")
                    #expect(queue.count == 2)
                } else {
                    #expect(queue.count == 1)
                }
                let reply = try #require(queue.last)
                #expect(reply.hasPrefix("[_return_measure|->"))
                #expect(reply.contains("result|->\(value)") && reply.contains("site|->\(site)"))
            } else {
                #expect(queue.isEmpty)
            }
            let outgoing = transitions.filter { $0.source?.value == state.value }
            try #require(outgoing.count == 1, "\(label) from \(state.value) has edges \(outgoing)")
            #expect(outgoing[0].action?.name == label)
            state = try #require(outgoing[0].target)
        }
    }
}
