import Foundation
import SwiftTLA
import SwiftTLACompiler
import Testing
@testable import UpstreamParity

struct GraphMutationTests {
    @Test("both graph comparisons reject swapped empty-jug labels and an omitted initial flag")
    func waterJugMutationsPreserveAllOtherGraphFacts() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let native = root.appendingPathComponent("native")
        try FileManager.default.createDirectory(at: native, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let volumes = [(3, 5), (0, 5), (3, 0)]
        let actions = ["EmptySmallJug", "EmptyBigJug"]
        let declared = actions.map { RenderedAction(sourceName: $0, arguments: [], renderedName: $0) }
        let states = volumes.map { CanonicalState(bindings: ["small": .integer($0.0), "big": .integer($0.1)]) }
        let small = try #require(TLAStateProjection.Token(validating: "small"))
        let big = try #require(TLAStateProjection.Token(validating: "big"))
        let keys = try volumes.map { smallVolume, bigVolume in
            try CanonicalBinaryState.encode(TLAStateProjection(validating: [
                .init(token: small, value: .int(smallVolume)), .init(token: big, value: .int(bigVolume))
            ]))
        }
        let initial: Set<Int> = [0, 1]
        var writer = try BinaryGraphEvidenceWriter(to: native.appendingPathComponent("machine.bin.gz"), caseID: "fixture")
        for (index, action) in actions.enumerated() {
            try writer.action(id: UInt32(index), name: action)
        }
        for (index, key) in keys.enumerated() {
            try writer.state(id: UInt64(index), key: key, initial: initial.contains(index))
        }
        try writer.edge(source: 0, action: 0, target: 1)
        try writer.edge(source: 0, action: 1, target: 2)
        try writer.finish(completion: 0)

        func graph(_ flags: Set<Int>, actionIDs: [Int]) throws -> GraphRun {
            let edges = actionIDs.enumerated().map { destination, id in
                CanonicalEdge(source: states[0].key, action: actions[id], target: states[destination + 1].key)
            }
            return try GraphRun(isComplete: true,
                graph: CanonicalGraph(initialStates: states.indices.filter(flags.contains).map { states[$0] },
                    states: states, edges: edges), observableActions: Set(actions), outcome: .noViolation)
        }
        func referenceGraph(_ flags: Set<Int>, actionIDs: [Int]) throws -> Data {
            try tlcGraph(keys: keys, initial: flags, actions: actions.map { ($0, "") },
                edges: actionIDs.enumerated().map { (source: 0, action: $0.element, target: $0.offset + 1) })
        }
        let original = try graph(initial, actionIDs: [0, 1])
        let generated = root.appendingPathComponent("generated.bin")
        try referenceGraph(initial, actionIDs: [0, 1]).write(to: generated)
        for (flags, labels, expected) in [(initial, [0, 1], nil), (initial, [1, 0], "complete labeled edge set"),
                                          ([0], [0, 1], "initial state set")] as [(Set<Int>, [Int], String?)] {
            let changed = try graph(flags, actionIDs: labels)
            let comparison = compareFiniteGraphs(tlc: changed, swift: original)
            if flags != initial {
                try #require(comparison.differences == [
                    .initialStates(tlc: changed.graph.initialStateKeys, swift: original.graph.initialStateKeys)
                ])
            } else if labels != [0, 1] {
                try #require(comparison.differences == [.edges(tlc: changed.graph.edges, swift: original.graph.edges)])
            } else {
                try #require(comparison.matches)
            }

            let reference = root.appendingPathComponent("reference.bin")
            try referenceGraph(flags, actionIDs: labels).write(to: reference)
            try #require(try ValidationEvidenceComparison.compareNativeReferenceGraph(caseID: "fixture", native: native,
                reference: reference, actions: declared, in: root) == expected)
            try #require(try ValidationEvidenceComparison.compareTLCGraphs(caseID: "fixture",
                generated: generated, reference: reference, actions: declared, in: root, maximumGeneratedStates: 3) == expected)
        }
        print("Semantic probe · jug-graph · mutations=rejected")
    }

    @Test("independent action spellings select the same distinct invocation labels in both graph readers")
    func preservesDistinctInvocationFamilies() throws {
        let arguments: [(value: TLAValue, printed: String)] = [
            (.int(-7), "-7"),
            (.string("-7"), #""-7""#),
            (.bool(true), "TRUE"),
            (.string("TRUE"), #""TRUE""#),
            (.constant("member"), "member"),
            (.string("member"), #""member""#),
            (.string("a b"), #""a b""#),
            (.string("ab"), #""ab""#),
            (.string("é"), #""__SwiftTLA_UTF8_V1__C3A9""#),
            (.string("e\u{301}"), #""__SwiftTLA_UTF8_V1__65CC81""#),
            (.tuple([.int(-7)]), "<< -7 >>"),
            (.set([.int(-7)]), "{ -7 }"),
            (.record(["x": .int(7), "y": .bool(true)]), "[y |-> TRUE, x |-> 7]")
        ]
        let actions = arguments.enumerated().map {
            RenderedAction(sourceName: "Invoke", arguments: [$0.element.value], renderedName: "invocation_\($0.offset)")
        }
        try #require(Set(actions.map(\.emittedInvocationName)).count == arguments.count)
        let token = try #require(TLAStateProjection.Token(validating: "x"))
        let keys = try (0...arguments.count).map { value in
            try CanonicalBinaryState.encode(TLAStateProjection(validating: [.init(token: token, value: .int(value))]))
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let native = root.appendingPathComponent("native")
        try FileManager.default.createDirectory(at: native, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let edges = arguments.indices.map { (source: 0, action: $0, target: $0 + 1) }
        var writer = try BinaryGraphEvidenceWriter(to: native.appendingPathComponent("machine.bin.gz"), caseID: "fixture")
        for (index, action) in actions.enumerated() {
            try writer.action(id: UInt32(index), name: action.emittedInvocationName)
        }
        for (index, key) in keys.enumerated() {
            try writer.state(id: UInt64(index), key: key, initial: index == 0)
        }
        for edge in edges {
            try writer.edge(source: UInt64(edge.source), action: UInt32(edge.action), target: UInt64(edge.target))
        }
        try writer.finish(completion: 0)

        let reference = root.appendingPathComponent("calls.bin")
        func compare(_ spellings: [String]) throws -> String? {
            let declarations = spellings.map { ("Invoke", "<Invoke(\($0)) line 1, col 1 to line 1, col 8 of module Fixture>") }
            try tlcGraph(keys: keys, initial: [0], actions: declarations, edges: edges).write(to: reference)
            return try ValidationEvidenceComparison.compareNativeReferenceGraph(caseID: "fixture", native: native,
                reference: reference, actions: actions, in: root)
        }
        let printed = arguments.map(\.printed)
        #expect(try compare(printed) == nil)
        for (first, second) in [(0, 1), (2, 3), (4, 5), (6, 7), (8, 9), (10, 11)] {
            var changed = printed
            changed.swapAt(first, second)
            #expect(try compare(changed) == "complete labeled edge set")
        }
    }

    private func tlcGraph(keys: [Data], initial: Set<Int>, actions: [(name: String, location: String)],
        edges: [(source: Int, action: Int, target: Int)]) throws -> Data {
        var body = Data("STLAGRF2".utf8)
        body.append(1)
        append("fixture", to: &body)
        append("00000000-0000-4000-8000-000000000001", to: &body)
        for (ordinal, key) in keys.enumerated() {
            body.append(2)
            append(UInt64(100 + ordinal), to: &body)
            body.append(initial.contains(ordinal) ? 1 : 0)
            append(UInt32(key.count), to: &body)
            body.append(key)
        }
        for (id, action) in actions.enumerated() {
            body.append(1)
            append(UInt32(id), to: &body)
            append(action.name, to: &body)
            append(action.location, to: &body)
        }
        for edge in edges {
            body.append(3)
            append(UInt64(100 + edge.source), to: &body)
            append(UInt32(edge.action), to: &body)
            append(UInt64(100 + edge.target), to: &body)
        }
        let hexDigest = Array(SHA256.hex(body).utf8)
        let digest = try stride(from: 0, to: hexDigest.count, by: 2).map { offset in
            try #require(UInt8(String(decoding: hexDigest[offset..<(offset + 2)], as: UTF8.self), radix: 16))
        }
        body.append(255)
        for count in [keys.count, initial.count, edges.count, 0, 0, 0, 0, 0] {
            append(UInt64(count), to: &body)
        }
        body.append(0)
        body.append(contentsOf: digest)
        return body
    }

    private func append(_ value: String, to bytes: inout Data) {
        append(UInt32(value.utf8.count), to: &bytes)
        bytes.append(contentsOf: value.utf8)
    }

    private func append<Integer: FixedWidthInteger>(_ value: Integer, to bytes: inout Data) {
        var bigEndian = value.bigEndian
        withUnsafeBytes(of: &bigEndian) { bytes.append(contentsOf: $0) }
    }
}
