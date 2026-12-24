import Foundation
@testable import SwiftTLA

/// A state graph as exact values: each state is the record of the export's variables, each edge its step's name.
/// TLC's graph of a shape's export (Tests/Fixtures/CompositionShapes) and the composer's graph are both read into
/// this, so they compare state for state and edge for edge, with records compared field by field (TLC prints a
/// record's fields in its own order).
struct HeldGraph: Equatable {
    struct Edge: Hashable, CustomStringConvertible {
        let from: TLARecord
        let step: String
        let to: TLARecord
        var description: String { "\(TLAValue.record(from)) -\(step)-> \(TLAValue.record(to))" }
    }

    var starts: Set<TLARecord> = []
    var states: Set<TLARecord> = []
    var edges: Set<Edge> = []

    /// TLC's graph of the shape's export: one line per start state, and one per edge, `from -step-> to`.
    /// TLC's graph of `name`, from Tests/Fixtures/CompositionShapes, or from `directory` under Tests/Fixtures.
    init(golden name: String, in directory: String = "CompositionShapes") throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(directory)/\(name).graph")
        for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
            if let arrow = line.range(of: " -"), let tail = line.range(of: "-> ", range: arrow.upperBound..<line.endIndex) {
                let from = try Self.state(String(line[..<arrow.lowerBound]))
                let to = try Self.state(String(line[tail.upperBound...]))
                edges.insert(Edge(from: from, step: String(line[arrow.upperBound..<tail.lowerBound]), to: to))
                states.formUnion([from, to])
            } else {
                let start = try Self.state(String(line))
                starts.insert(start)
                states.insert(start)
            }
        }
    }

    /// The composer's graph, in the export's layout.
    init(_ composition: LinkedComposition, _ graph: LinkedCompositionGraph) {
        let formal = graph.states.map(composition.formal)
        starts = Set(graph.starts.map { formal[$0] })
        states = Set(formal)
        edges = Set(graph.edges.map { Edge(from: formal[$0.from], step: $0.step, to: formal[$0.to]) })
    }

    static func state(_ text: String) throws -> TLARecord {
        var parser = HeldValueReader(Array(text))
        return try parser.variables()
    }
}

/// Reads a value as TLC prints it in a held graph.
struct HeldValueReader {
    struct Malformed: Error, CustomStringConvertible { let description: String }
    let text: [Character]
    var at = 0
    init(_ text: [Character]) { self.text = text }

    /// `name=value,name=value,…`
    mutating func variables() throws -> TLARecord {
        var fields: [TLARecord.Field] = []
        while at < text.count {
            let name = identifier()
            try expect("=")
            fields.append(.init(name, try value()))
            if at < text.count { try expect(",") }
        }
        return TLARecord(fields)
    }

    private func peek(_ literal: String) -> Bool {
        let characters = Array(literal)
        return at + characters.count <= text.count && Array(text[at..<at + characters.count]) == characters
    }
    private mutating func expect(_ literal: String) throws {
        guard peek(literal) else { throw Malformed(description: "expected \(literal) at \(at) in \(String(text))") }
        at += literal.count
    }
    private mutating func identifier() -> String {
        let start = at
        while at < text.count, text[at].isLetter || text[at].isNumber || text[at] == "_" { at += 1 }
        return String(text[start..<at])
    }
    private mutating func list(until close: String) throws -> [TLAValue] {
        var items: [TLAValue] = []
        if peek(close) { at += close.count; return items }
        while true {
            items.append(try value())
            if peek(close) { at += close.count; return items }
            try expect(",")
        }
    }
    mutating func value() throws -> TLAValue {
        if peek("<<") { at += 2; return .tuple(try list(until: ">>")) }
        // A function: `(key:>value@@key:>value)`.
        if peek("(") {
            at += 1
            var pairs: [TLAValue: TLAValue] = [:]
            while true {
                let key = try value()
                try expect(":>")
                pairs[key] = try value()
                if peek(")") { at += 1; return .function(pairs) }
                try expect("@@")
            }
        }
        if peek("{") { at += 1; return .set(Set(try list(until: "}"))) }
        if peek("[") {
            at += 1
            var fields: [TLARecord.Field] = []
            while true {
                let name = identifier()
                try expect("|->")
                fields.append(.init(name, try value()))
                if peek("]") { at += 1; return .record(TLARecord(fields)) }
                try expect(",")
            }
        }
        if peek("\"") {
            at += 1
            let start = at
            while at < text.count, text[at] != "\"" { at += 1 }
            defer { at += 1 }
            return .string(String(text[start..<at]))
        }
        let start = at
        if peek("-") { at += 1 }
        while at < text.count, text[at].isLetter || text[at].isNumber || text[at] == "_" { at += 1 }
        let word = String(text[start..<at])
        switch word {
        case "TRUE": return .bool(true)
        case "FALSE": return .bool(false)
        case "": throw Malformed(description: "no value at \(at) in \(String(text))")
        default: return Int(word).map(TLAValue.int) ?? .constant(word)
        }
    }
}
