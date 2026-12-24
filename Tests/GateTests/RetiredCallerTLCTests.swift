import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct RetiredCallerTLCTests {
    static func read() throws -> Model {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("CheckFixtures")
        let fixture = folder.appendingPathComponent("RetiredCallerFixtures.swift")
        let services = try String(contentsOf: folder.appendingPathComponent("DirectedCallsFixtures.swift"), encoding: .utf8)
        let source = services + "\n" + (try String(contentsOf: fixture, encoding: .utf8))
        let result = Gate.check(source: source, file: fixture.path, copies: ["buyers": 1])
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "RetiredCallerStore" })
    }

    @Test func oneBoundIDAndFairCopyTurns() throws {
        let model = try Self.read()
        let module = try model.exported()
        let process = try #require(model.processes.first { $0.name.swift.hasPrefix("buyers.") })
        #expect(process.copy?.type == .identifier("Checkout"))
        #expect(process.linked)
        #expect(process.steps.count == 2)
        for step in process.steps { #expect(model.actions[step].fairness == .weakEach) }
        #expect(module.configuration.contains("CONSTANT CheckoutIDs = {Checkout1}"))
        #expect(module.configuration.contains("INVARIANT NoQueueOverfill"))
        #expect(module.configuration.contains("INVARIANT NoUnacceptedMessage"))
        #expect(module.configuration.contains("INVARIANT TypeOK"))
        let witness = try #require(module.reachability["reinserted"])
        #expect(witness.contains("INVARIANT reinserted_unreached"))
    }

    struct Message: Equatable {
        let retired: Bool
        let result: Bool?

        static let request = Self(retired: false, result: nil)
        static let oldRequest = Self(retired: true, result: nil)
        static let answer = Self(retired: false, result: true)
        static let oldAnswer = Self(retired: true, result: true)
        static let refusal = Self(retired: false, result: false)
    }

    struct Snapshot: Equatable {
        let phase: Int
        let available: Bool
        let buyer: [String: String]?
        let inbox: [Message]
        let outbox: [Message]
    }

    struct Projection {
        typealias State = CheckedOutputTLCTests.Event.State
        let route: String
        let resultField: String
        let start: String
        let resume: String
        let finished: String
        let none: String
        let send: String
        let commit: String
        let serve: String
        let deliver: String
        let terminating: String

        init(_ model: Model) throws {
            let module = try model.exported()
            let process = try #require(model.processes.first { $0.name.swift.hasPrefix("buyers.") })
            try #require(process.steps.count == 2 && process.positions.cases.count == 3)
            let positions = process.positions.cases.map { "\"" + $0.text + "\"" }
            start = positions[0]
            resume = positions[1]
            finished = positions[2]
            none = module.identifiers.none.text
            send = module.identifiers.orderedActions[process.steps[0]].text
            commit = module.identifiers.orderedActions[process.steps[1]].text
            serve = try #require(module.identifiers.actions.first { $0.value == "$inventory.receive" }).key.text
            deliver = try #require(module.identifiers.actions.first { $0.value == "$inventory.outputs" }).key.text
            terminating = try #require(module.identifiers.terminating).text

            guard case .dictionary(.identifier("Checkout"), .record(let buyer)) = model.fields[process.position.index].type else {
                throw ShapeError.copy
            }
            resultField = try #require(buyer.fields.first { $0.type == .optional(.bool) }).name
            let inbox = try #require(model.fields.first { $0.name.swift == "$inventory.inbox" })
            guard case .array(.enumeration(let inputs)) = inbox.type,
                  let reserve = inputs.cases.first(where: { $0.name == "reserve" }),
                  case .enumeration(let addresses)? = reserve.fields.first(where: { $0.name == "_caller" })?.type else {
                throw ShapeError.message
            }
            try #require(addresses.cases.count == 1)
            let address = try #require(addresses.cases.first)
            #expect(address.name.hasPrefix("buyers."))
            #expect(address.fields.first { $0.name == "copy" }?.type == .identifier("Checkout"))
            route = address.text
        }

        enum ShapeError: Error { case copy, message }

        func caller(position: String, waiting: Bool = false, result: String, answered: Bool = false) -> [String: String] {
            ["position": position, "process_waiting": waiting ? "TRUE" : "FALSE", resultField: result,
             "answered": answered ? "TRUE" : "FALSE", "reserved": "FALSE"]
        }

        var fresh: [String: String] { caller(position: start, result: none) }
        var waiting: [String: String] { caller(position: start, waiting: true, result: none) }
        var ready: [String: String] { caller(position: resume, result: "FALSE") }
        var done: [String: String] { caller(position: finished, result: "FALSE", answered: true) }

        func messages(_ value: String, replies: Bool) throws -> [Message] {
            try #require(value.hasPrefix("<<") && value.hasSuffix(">>"))
            return try DirectedStoreGraphTests.fields(String(value.dropFirst(2).dropLast(2))).map { entry in
                let envelope = try DirectedStoreGraphTests.record(entry)
                let tag = replies ? "_return_reserve" : "reserve"
                try #require(Set(envelope.keys) == [tag])
                let body = try DirectedStoreGraphTests.record(#require(envelope[tag]))
                try #require(Set(body.keys) == (replies ? ["_caller", "result"] : ["_caller"]))
                let caller = try DirectedStoreGraphTests.record(#require(body["_caller"]))
                try #require(Set(caller.keys) == [route])
                let identity = try DirectedStoreGraphTests.record(#require(caller[route]))
                try #require(Set(identity.keys) == ["site", "retired", "copy"])
                #expect(identity["site"] == "0")
                #expect(identity["copy"] == "Checkout1")
                try #require(identity["retired"] == "TRUE" || identity["retired"] == "FALSE")
                let result = body["result"]
                if replies { try #require(result == "TRUE" || result == "FALSE") }
                return Message(retired: identity["retired"] == "TRUE", result: result.map { $0 == "TRUE" })
            }
        }

        func state(_ state: State) throws -> Snapshot {
            let bindings = Dictionary(uniqueKeysWithValues: state.bindings.map { ($0.name, $0.tla.filter { !$0.isWhitespace }) })
            let phaseText = try #require(bindings["phase"])
            let phase = try #require(Int(phaseText))
            let inventory = try DirectedStoreGraphTests.record(#require(bindings["inventory"]))
            try #require(inventory == ["available": "TRUE"] || inventory == ["available": "FALSE"])
            let buyers = try #require(bindings["buyers"])
            let buyer: [String: String]?
            if buyers == "<<>>" {
                buyer = nil
            } else {
                let prefix = "(Checkout1:>"
                try #require(buyers.hasPrefix(prefix) && buyers.hasSuffix(")"), "\(buyers)")
                buyer = try DirectedStoreGraphTests.record(String(buyers.dropFirst(prefix.count).dropLast()))
            }
            return try Snapshot(phase: phase, available: inventory["available"] == "TRUE", buyer: buyer,
                inbox: messages(#require(bindings["inventory_inbox"]), replies: false),
                outbox: messages(#require(bindings["inventory_outbox"]), replies: true))
        }
    }
}

extension CheckedOutputTLCTests {
    private struct RetiredCallerCursor {
        var current: Event.State
        let edges: [Event]
        let projection: RetiredCallerTLCTests.Projection

        mutating func advance(_ expected: RetiredCallerTLCTests.Snapshot, enabled: Set<String>, taking action: String) throws {
            let actual = try projection.state(current)
            #expect(actual == expected, "\(current.value)")
            let choices = edges.filter { $0.source?.value == current.value }
            #expect(Set(choices.compactMap { $0.action?.name }) == enabled, "\(current.value)")
            let selected = choices.filter { $0.action?.name == action }
            try #require(selected.count == 1, "\(action) from \(current.value) has edges \(selected)")
            current = try #require(selected.first?.target)
        }
    }

    @Test func retiredCallRoutesSurviveRemovalButCannotResumeTheNewCopy() throws {
        let model = try RetiredCallerTLCTests.read()
        let projection = try RetiredCallerTLCTests.Projection(model)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, path) = try runTLC(model, in: directory)
        try #require(status == 0, "\(log)")
        let events = try Data(contentsOf: path).split(separator: 10).map { try JSONDecoder().decode(Event.self, from: Data($0)) }
        let start = try #require(events.first { $0.type == "initial" }?.state)
        let edges = Event.transitions(in: events)
        let p = projection

        // For every retirement/dequeue edge in the bounded graph, the old address
        // and service result survive unchanged except for the retirement flag.
        for edge in edges {
            let source = try p.state(#require(edge.source))
            let target = try p.state(#require(edge.target))
            switch edge.action?.name {
            case "remove":
                #expect(target.phase == 2 && target.buyer == nil)
                #expect(target.available == source.available)
                #expect(target.inbox == source.inbox.map { .init(retired: true, result: $0.result) })
                #expect(target.outbox == source.outbox.map { .init(retired: true, result: $0.result) })
            case p.serve:
                let request = try #require(source.inbox.first)
                #expect(target.inbox == Array(source.inbox.dropFirst()))
                #expect(target.outbox == source.outbox + [.init(retired: request.retired, result: source.available)])
                #expect(!target.available && target.buyer == source.buyer && target.phase == source.phase)
            case p.deliver where source.outbox.first?.retired == true:
                #expect(target.outbox == Array(source.outbox.dropFirst()))
                #expect(target.inbox == source.inbox && target.buyer == source.buyer)
                #expect(target.available == source.available && target.phase == source.phase)
            default: break
            }
        }

        // Follow both of the native regression's exact interleavings. Enabled labels
        // at each boundary rule out a premature resume, an absent-copy turn, or an
        // extra delivery; all record fields and both FIFO sequences are compared.
        for servedBeforeRemoval in [false, true] {
            var cursor = RetiredCallerCursor(current: start, edges: edges, projection: p)
            try cursor.advance(.init(phase: 0, available: true, buyer: nil, inbox: [], outbox: []), enabled: ["add"], taking: "add")
            try cursor.advance(.init(phase: 1, available: true, buyer: p.fresh, inbox: [], outbox: []),
                enabled: ["remove", p.send], taking: p.send)
            try cursor.advance(.init(phase: 1, available: true, buyer: p.waiting, inbox: [.request], outbox: []),
                enabled: ["remove", p.serve], taking: servedBeforeRemoval ? p.serve : "remove")
            if servedBeforeRemoval {
                try cursor.advance(.init(phase: 1, available: false, buyer: p.waiting, inbox: [], outbox: [.answer]),
                    enabled: ["remove", p.deliver], taking: "remove")
            }
            let oldInbox: [RetiredCallerTLCTests.Message] = servedBeforeRemoval ? [] : [.oldRequest]
            let oldOutbox: [RetiredCallerTLCTests.Message] = servedBeforeRemoval ? [.oldAnswer] : []
            let oldWire = servedBeforeRemoval ? p.deliver : p.serve
            try cursor.advance(.init(phase: 2, available: !servedBeforeRemoval, buyer: nil, inbox: oldInbox, outbox: oldOutbox),
                enabled: ["replace", oldWire], taking: "replace")
            try cursor.advance(.init(phase: 3, available: !servedBeforeRemoval, buyer: p.fresh, inbox: oldInbox, outbox: oldOutbox),
                enabled: [p.send, oldWire], taking: p.send)
            if !servedBeforeRemoval {
                try cursor.advance(.init(phase: 3, available: true, buyer: p.waiting, inbox: [.oldRequest, .request], outbox: []),
                    enabled: [p.serve], taking: p.serve)
            }
            try cursor.advance(.init(phase: 3, available: false, buyer: p.waiting, inbox: [.request], outbox: [.oldAnswer]),
                enabled: [p.serve, p.deliver], taking: p.deliver)
            try cursor.advance(.init(phase: 3, available: false, buyer: p.waiting, inbox: [.request], outbox: []),
                enabled: [p.serve], taking: p.serve)
            try cursor.advance(.init(phase: 3, available: false, buyer: p.waiting, inbox: [], outbox: [.refusal]),
                enabled: [p.deliver], taking: p.deliver)
            try cursor.advance(.init(phase: 3, available: false, buyer: p.ready, inbox: [], outbox: []),
                enabled: [p.commit], taking: p.commit)
            try cursor.advance(.init(phase: 3, available: false, buyer: p.done, inbox: [], outbox: []),
                enabled: [p.terminating], taking: p.terminating)
        }
    }

    @Test func reinsertedCallerIsReachableInTheBoundedExport() throws {
        let model = try RetiredCallerTLCTests.read()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, log, _) = try runTLC(model, in: directory, reaching: "reinserted")
        try #require(status != 0 && log.contains("Invariant reinserted_unreached is violated"), "\(log)")
        let last = try #require(log.range(of: "State 4:"), "\(log)")
        let trace = log[last.upperBound...].filter { !$0.isWhitespace }
        #expect(trace.contains("phase=3"))
        #expect(trace.contains("Checkout1:>"))
    }
}
