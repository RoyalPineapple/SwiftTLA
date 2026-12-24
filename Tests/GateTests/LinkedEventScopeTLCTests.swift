import Foundation
import SwiftTLACheckedModel
import SwiftTLAExport
import SwiftTLAGateCore
import Testing

struct LinkedEventScopeTLCTests {
    private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("CheckFixtures/LinkedEventScopeFixtures.swift")

    static func checked(replacing original: String = "", with mutant: String = "") throws -> Gate.Result {
        let source = try String(contentsOf: fixture, encoding: .utf8)
        if !original.isEmpty { try #require(source.components(separatedBy: original).count == 2) }
        let input = original.isEmpty ? source : source.replacingOccurrences(of: original, with: mutant)
        return Gate.check(source: input, file: fixture.path)
    }

    static func model(replacing original: String = "", with mutant: String = "") throws -> Model {
        let result = try checked(replacing: original, with: mutant)
        try #require(result.diagnostics.isEmpty, "\(result.diagnostics)")
        return try #require(result.models.first { $0.name.swift == "ScopedDebugOwner" })
    }

    static func pending(bound: Int) throws -> Model {
        try model(replacing: "    @Reachable var bothRequestedAndReceived", with: """
                @Invariant var pendingBound: Bool { pendingDeliveries.count <= \(bound) }
                @Reachable var bothRequestedAndReceived
            """)
    }

    @Test func anUnobservedOutputStillRequiresAnExplicitHandler() throws {
        let result = try Self.checked(replacing: "    @Outputs(of: \\Self.$dropped)\n", with: "")
        #expect(result.diagnostics.contains { $0.message == "`$dropped` has outputs: take them in an `@Outputs(of: \\Self.$dropped)` method." })
        #expect(!result.models.contains { $0.name.swift == "ScopedDebugOwner" })
    }
}

extension CheckedOutputTLCTests {
    private struct DebugSide {
        let sent: Int
        let phase: Int
        let debug: Int
        let waiting: Bool
        var payload: Int? = nil
        var received = false
    }

    @Test func discardedEventsNeverEnterThePhysicalOutbox() throws {
        // Both independently scheduled emitters choose a private bit on the first receive and
        // reset it on the second. Enumerate the local states and their labeled edges by hand.
        let initial = DebugSide(sent: 0, phase: 0, debug: 0, waiting: false)
        let first = DebugSide(sent: 1, phase: 0, debug: 0, waiting: true)
        let zero = DebugSide(sent: 1, phase: 1, debug: 0, waiting: false)
        let one = DebugSide(sent: 1, phase: 1, debug: 1, waiting: false)
        let zeroWaiting = DebugSide(sent: 2, phase: 1, debug: 0, waiting: true)
        let oneWaiting = DebugSide(sent: 2, phase: 1, debug: 1, waiting: true)
        let done = DebugSide(sent: 2, phase: 2, debug: 0, waiting: false)
        let saidZero = DebugSide(sent: 2, phase: 2, debug: 0, waiting: false, payload: 0)
        let saidOne = DebugSide(sent: 2, phase: 2, debug: 0, waiting: false, payload: 1)
        let delivered = DebugSide(sent: 2, phase: 2, debug: 0, waiting: false, received: true)
        let dropped = [initial, first, zero, one, zeroWaiting, oneWaiting, done]
        let retained = [initial, first, zero, one, zeroWaiting, oneWaiting, saidZero, saidOne, delivered]
        let droppedEdges: [(Int, String, Int)] = [
            (0, "advanceDropped", 1), (1, "dropped_receive", 2), (1, "dropped_receive", 3),
            (2, "advanceDropped", 4), (3, "advanceDropped", 5), (4, "dropped_receive", 6), (5, "dropped_receive", 6)
        ]
        let retainedEdges: [(Int, String, Int)] = [
            (0, "advanceRetained", 1), (1, "retained_receive", 2), (1, "retained_receive", 3),
            (2, "advanceRetained", 4), (3, "advanceRetained", 5), (4, "retained_receive", 6), (5, "retained_receive", 7),
            (6, "receive", 8), (7, "receive", 8)
        ]
        func values(_ side: DebugSide, role: String) -> [String: String] {
            [role: "[debug|->\(side.debug),phase|->\(side.phase)]", role + "Sent": String(side.sent),
             role + "_inbox": side.waiting ? "<<[advance|-><<>>]>>" : "<<>>",
             role + "_outbox": side.payload.map { "<<[announced|->[value|->\($0)]]>>" } ?? "<<>>"]
        }
        func state(_ left: DebugSide, _ right: DebugSide) -> String {
            var bindings = values(left, role: "dropped").merging(values(right, role: "retained")) { first, _ in first }
            bindings["received"] = right.received ? "TRUE" : "FALSE"
            return bindings.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ",")
        }
        var expected: Set<String> = [state(initial, initial)]
        for (from, action, to) in droppedEdges {
            for right in retained {
                expected.insert("\(state(dropped[from], right)) -\(action)-> \(state(dropped[to], right))")
            }
        }
        for (from, action, to) in retainedEdges {
            for left in dropped {
                expected.insert("\(state(left, retained[from])) -\(action)-> \(state(left, retained[to]))")
            }
        }
        #expect(expected.count == 127)
        // The extra claim exercises pendingDeliveries on the actual owner. At most one message
        // per role is pending: each inbox carries one request or the retained outbox one event.
        let model = try LinkedEventScopeTLCTests.pending(bound: 2)
        let output = try model.exported()
        #expect(output.configuration.contains("INVARIANT pendingBound"))
        let actual = try graph(model, count: 63) { snapshot in
            try snapshot.bindings.sorted { $0.name < $1.name }.map { binding in
                let value = binding.tla.filter { !$0.isWhitespace }
                guard binding.name == "dropped" || binding.name == "retained" else { return "\(binding.name)=\(value)" }
                let record = try DirectedStoreGraphTests.record(value)
                let normalized = record.sorted { $0.key < $1.key }.map { "\($0.key)|->\($0.value)" }.joined(separator: ",")
                return "\(binding.name)=[\(normalized)]"
            }.joined(separator: ",")
        }
        #expect(actual == expected)
        #expect(!actual.contains { $0.contains(" -ignore-> ") })
        #expect(actual.contains { $0.contains("retained_outbox=<<[announced|->[value|->0]]>>") && $0.contains(" -receive-> ") })
        #expect(actual.contains { $0.contains("retained_outbox=<<[announced|->[value|->1]]>>") && $0.contains(" -receive-> ") })
    }

    @Test func twoPendingRequestsDisproveASingleMessageBound() throws {
        let model = try LinkedEventScopeTLCTests.pending(bound: 1)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        #expect(stdout.contains("Invariant pendingBound is violated"), "\(stdout)")
        let compact = stdout.filter { !$0.isWhitespace }
        #expect(compact.contains("dropped_inbox=<<[advance|-><<>>]>>"))
        #expect(compact.contains("retained_inbox=<<[advance|-><<>>]>>"))
    }

    @Test func discardingAnEventDoesNotAcceptARefusedInput() throws {
        let model = try LinkedEventScopeTLCTests.model(replacing: "try #when(phase < 2)", with: "try #when(phase < 1)")
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (status, stdout, _) = try runTLC(model, in: directory)
        #expect(status != 0)
        #expect(stdout.contains("Invariant NoUnacceptedMessage is violated"), "\(stdout)")
    }
}
