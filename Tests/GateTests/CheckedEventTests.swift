import Foundation
import Testing

struct CheckedEventTests {
    private typealias Event = CheckedOutputTLCTests.Event

    private static func state(_ value: Int) -> [String: Any] {
        ["fingerprint": String(value + 1), "level": value + 1,
         "bindings": [["ordinal": 0, "name": "x", "tla": String(value)]]]
    }

    private static func action(_ name: String, invocation: String, line: Int) -> [String: Any] {
        ["name": name, "location": "<\(invocation) line \(line), col 1 to line \(line), col 8 of module Fixture>", "named": true]
    }

    private static func decode(type: String, sequence: Int, fields: [String: Any]) throws -> Event {
        let record = fields.merging([
            "schema": "swifttla.tlc.graph-events", "version": 3, "type": type, "seq": sequence,
            "runId": "00000000-0000-4000-8000-000000000001", "caseId": "Fixture"
        ]) { first, _ in first }
        return try JSONDecoder().decode(Event.self, from: JSONSerialization.data(withJSONObject: record))
    }

    private static func transition(
        _ action: [String: Any], resolved: [[String: Any]]? = nil, sequence: Int, seen: Bool = false
    ) throws -> Event {
        try decode(type: "transition", sequence: sequence, fields: [
            "callback": "writeState.action", "source": state(0), "target": state(1), "action": action,
            "resolvedActions": resolved ?? [action], "stateFlags": ["raw": seen ? 1 : 0, "seen": seen, "notInModel": false],
            "visualization": "none", "predicateLocation": NSNull(), "reachable": "reachable"
        ])
    }

    @Test func repeatedCallbacksKeepParallelLabelsAndArgumentIdentities() throws {
        let first = Self.action("Step", invocation: "Step(0)", line: 1)
        let second = Self.action("Step", invocation: "Step(1)", line: 1)
        let other = Self.action("Alternate", invocation: "Alternate", line: 2)
        let initial = try Self.decode(type: "initial", sequence: 1, fields: ["callback": "writeState.initial", "state": Self.state(0)])
        let zero = try Self.transition(first, sequence: 2)
        let one = try Self.transition(second, sequence: 3, seen: true)
        let alternate = try Self.transition(other, sequence: 4, seen: true)
        let repeated = try Self.transition(first, sequence: 5, seen: true)
        let repeatedAlternate = try Self.transition(other, sequence: 6, seen: true)

        let edges = Event.transitions(in: [initial, zero, one, alternate, repeated, repeatedAlternate])
        #expect(edges == [zero, one, alternate])
        #expect(edges.allSatisfy { $0.source?.value == "x=0" && $0.target?.value == "x=1" })
        #expect(edges.compactMap { $0.action?.name } == ["Step", "Step", "Alternate"])
        #expect(edges.compactMap { $0.action?.location } == [first, second, other].compactMap { $0["location"] as? String })
    }

    @Test func instanceCallbackRetainsEveryResolvedInvocation() throws {
        let instance = Self.action("Next", invocation: "Next", line: 3)
        let first = Self.action("Step", invocation: "Step(0)", line: 1)
        let second = Self.action("Step", invocation: "Step(1)", line: 1)
        let callback = try Self.transition(instance, resolved: [first, second], sequence: 2)
        let repeated = try Self.transition(instance, resolved: [first, second], sequence: 3, seen: true)
        let oneResolved = try Self.transition(instance, resolved: [second], sequence: 4, seen: true)
        let edges = Event.transitions(in: [callback, repeated, oneResolved])
        #expect(edges == [callback, oneResolved])
        let resolved = try #require(edges.first?.resolvedActions)
        #expect(resolved.map(\.name) == ["Step", "Step"])
        #expect(resolved.map(\.location) == [first, second].compactMap { $0["location"] as? String })
    }
}
