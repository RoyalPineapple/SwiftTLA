import Foundation
import SwiftTLA

/// A state graph in a form both TLC's export and the Swift checker can be written in, so the two can be compared
/// although they name the same value differently (`p.m.rung` in the export is `pMRung` in Swift, a queue is a
/// sequence there and a list of deliveries here).
///
/// A state is the multiset of the author's own fields with their values (whichever member holds them) and the
/// length of each queue that holds a message (TLC writes a function with no copies yet as `<<>>`, so empty queues
/// are left out on both sides). Two graphs are the same when one renames to the other edge for edge: an isomorphism that
/// keeps each state's multiset and which states are starts. What it does not see: which member holds a value, a
/// step's name, a message's contents beyond its queue's length, and the process position, which only the edges
/// show.
struct ShapeGraph: Equatable {
    var states: [[String]]
    var starts: Set<Int>
    var successors: [Set<Int>]

    /// The fields the generator gives its models (scripts/composition-shapes.py).
    static let authorFields = ["rung", "heard", "sent", "sentIDs", "innerHeard", "rang", "pinged", "asked", "ponged",
                               "got", "reply"]

    // MARK: TLC's graph, as Tests/Fixtures/CompositionShapes holds it

    init(held lines: Set<String>) throws {
        var index: [String: Int] = [:]
        var states: [[String]] = []
        var starts: Set<Int> = []
        var edges: [(Int, Int)] = []
        func node(_ text: String) throws -> Int {
            if let known = index[text] { return known }
            index[text] = states.count
            states.append(try Self.observe(heldState: text))
            return states.count - 1
        }
        for line in lines.sorted() {
            if let arrow = line.range(of: " -"), let tail = line.range(of: "-> ", range: arrow.upperBound..<line.endIndex) {
                edges.append((try node(String(line[..<arrow.lowerBound])), try node(String(line[tail.upperBound...]))))
            } else {
                starts.insert(try node(line))
            }
        }
        self.init(states: states, starts: starts, edges: edges)
    }

    init(states: [[String]], starts: Set<Int>, edges: [(Int, Int)]) {
        self.states = states
        self.starts = starts
        successors = Array(repeating: [], count: states.count)
        for (from, to) in edges { successors[from].insert(to) }
    }

    static func observe(heldState text: String) throws -> [String] {
        var parser = HeldValueParser(text: text)
        var found: [String] = []
        for (name, value) in try parser.topLevel() { collect(value, named: name, into: &found) }
        return found.sorted()
    }

    private static func collect(_ value: HeldValue, named name: String, into found: inout [String]) {
        if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
            switch value {
            case .sequence(let items): if !items.isEmpty { found.append("queue=\(items.count)") }
            case .function(let pairs): for (_, items) in pairs { collect(items, named: name, into: &found) }
            default: found.append("queue=?\(value)")
            }
            return
        }
        switch value {
        case .record(let fields): for (field, inner) in fields { collect(inner, named: field, into: &found) }
        case .function(let pairs): for (_, inner) in pairs { collect(inner, named: name, into: &found) }
        default:
            if authorFields.contains(name) { found.append("\(name)=\(value.canonical)") }
        }
    }

    // MARK: The Swift checker's graph

    static func observe(swift projection: TLAStateProjection) -> [String] {
        var found: [String] = []
        for entry in projection.entries {
            let token = entry.token.description
            if token.contains("_queue_") || token.hasPrefix("_queue") {
                switch entry.value {
                case .tuple(let items): if !items.isEmpty { found.append("queue=\(items.count)") }
                case .function(let lists):
                    for list in lists.values { if case .tuple(let items) = list, !items.isEmpty { found.append("queue=\(items.count)") } }
                default: found.append("queue=?")
                }
                continue
            }
            // `pMRung`, `mSelfInnerHeard`, `selfSentIDs`: the longest author field the token ends with.
            guard let field = authorFields.filter({ token.lowercased().hasSuffix($0.lowercased()) })
                .max(by: { $0.count < $1.count }) else { continue }
            if case .function(let values) = entry.value {
                for value in values.values { found.append("\(field)=\(HeldValue(value).canonical)") }
            } else {
                found.append("\(field)=\(HeldValue(entry.value).canonical)")
            }
        }
        return found.sorted()
    }

    // MARK: Comparison

    var edgeCount: Int { successors.reduce(0) { $0 + $1.count } }

    /// Whether `other` is this graph with its states renamed: same starts, same edges, same observations.
    func isIsomorphic(to other: ShapeGraph) -> Bool {
        guard states.count == other.states.count, starts.count == other.starts.count, edgeCount == other.edgeCount
        else { return false }
        let (mine, theirs) = Self.refine(self, other)
        guard mine.sorted() == theirs.sorted() else { return false }
        let predecessors = Self.predecessors(other)
        var mapping = Array(repeating: -1, count: states.count)
        var used = Array(repeating: false, count: states.count)
        let order = (0..<states.count).sorted { mine[$0] < mine[$1] }
        func consistent(_ a: Int, _ b: Int) -> Bool {
            for next in successors[a] where mapping[next] >= 0 { if !other.successors[b].contains(mapping[next]) { return false } }
            for (index, target) in mapping.enumerated() where target >= 0 && successors[index].contains(a) {
                if !predecessors[b].contains(target) { return false }
            }
            if successors[a].contains(a) != other.successors[b].contains(b) { return false }
            return true
        }
        func place(_ position: Int) -> Bool {
            if position == order.count { return true }
            let a = order[position]
            for b in 0..<other.states.count where !used[b] && theirs[b] == mine[a] && consistent(a, b) {
                mapping[a] = b; used[b] = true
                if place(position + 1) { return true }
                mapping[a] = -1; used[b] = false
            }
            return false
        }
        return place(0)
    }

    /// The graph written so that two graphs read the same exactly when `isIsomorphic` holds between them: one line per
    /// state, in an order that depends only on the graph's shape, each with whether it is a start, its observation and
    /// its successors by that order. The order comes from colour refinement; where a class does not split, each of its
    /// states is set apart in turn and the smallest text found wins.
    var canonicalForm: String {
        let predecessors = Self.predecessors(self)
        let own = states.indices.map { "\(starts.contains($0))|" + states[$0].joined(separator: ",") }
        var best: String?
        func search(_ colours: [String]) {
            let numbered = Self.refine(colours, successors: successors, predecessors: predecessors)
            var classes: [Int: [Int]] = [:]
            for (state, colour) in numbered.enumerated() { classes[colour, default: []].append(state) }
            if let tied = classes.filter({ $0.value.count > 1 }).min(by: { $0.key < $1.key }) {
                for state in tied.value {
                    var apart = numbered.map { String(format: "%08d", $0) }
                    apart[state] += "*"
                    search(apart)
                }
                return
            }
            let order = numbered.indices.sorted { numbered[$0] < numbered[$1] }
            let text = order.map { state in
                own[state] + " -> " + successors[state].map { numbered[$0] }.sorted().map(String.init).joined(separator: ",")
            }.joined(separator: "\n") + "\n"
            if best.map({ text < $0 }) ?? true { best = text }
        }
        search(own)
        return best ?? ""
    }

    /// Colour refinement of one graph from `colours`: each state's colour, numbered in the order of the colours' text, is
    /// refined by its successors' and predecessors' colours until no class splits.
    private static func refine(_ colours: [String], successors: [Set<Int>], predecessors: [Set<Int>]) -> [Int] {
        var colours = colours
        while true {
            let palette = Array(Set(colours)).sorted()
            let number = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($1, $0) })
            let numbered = colours.map { number[$0]! }
            let refined = colours.indices.map { state in
                "\(String(format: "%08d", numbered[state]));\(successors[state].map { numbered[$0] }.sorted());"
                    + "\(predecessors[state].map { numbered[$0] }.sorted())"
            }
            if Set(refined).count == palette.count { return numbered }
            colours = refined
        }
    }

    private static func predecessors(_ graph: ShapeGraph) -> [Set<Int>] {
        var result = Array(repeating: Set<Int>(), count: graph.states.count)
        for (from, targets) in graph.successors.enumerated() { for to in targets { result[to].insert(from) } }
        return result
    }

    /// Colour refinement run on both graphs together, so an equal colour means the same on both sides: a state's
    /// colour is its observation and whether it is a start, then repeatedly that with its successors' and
    /// predecessors' colours, until no class splits.
    private static func refine(_ a: ShapeGraph, _ b: ShapeGraph) -> ([Int], [Int]) {
        let graphs = [a, b]
        let preds = graphs.map(predecessors)
        var colours = graphs.map { graph in
            graph.states.indices.map { "\(graph.starts.contains($0))|" + graph.states[$0].joined(separator: ",") }
        }
        while true {
            let palette = Array(Set(colours.flatMap { $0 })).sorted()
            let number = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($1, $0) })
            let numbered = colours.map { $0.map { number[$0]! } }
            let refined = graphs.indices.map { side in
                graphs[side].states.indices.map { (node: Int) -> String in
                    let own: Int = numbered[side][node]
                    let after: [Int] = graphs[side].successors[node].map { numbered[side][$0] }.sorted()
                    let before: [Int] = preds[side][node].map { numbered[side][$0] }.sorted()
                    return "\(own);\(after);\(before)"
                }
            }
            if Set(refined.flatMap { $0 }).count == palette.count { return (numbered[0], numbered[1]) }
            colours = refined
        }
    }
}

/// A value as TLC writes it in a held graph.
indirect enum HeldValue: CustomStringConvertible {
    case scalar(String)
    case sequence([HeldValue])
    case set([HeldValue])
    case record([(String, HeldValue)])
    case function([(HeldValue, HeldValue)])

    init(_ value: TLAValue) {
        switch value {
        case .int(let number): self = .scalar("\(number)")
        case .bool(let truth): self = .scalar(truth ? "TRUE" : "FALSE")
        case .string(let text): self = .scalar("\"\(text)\"")
        case .constant(let name): self = .scalar(name)
        case .tuple(let items): self = .sequence(items.map(HeldValue.init))
        case .set(let items): self = .set(items.map(HeldValue.init))
        case .record(let record): self = .record(record.fields.map { ($0.name, HeldValue($0.value)) })
        case .function(let pairs): self = .function(pairs.map { (HeldValue($0.key), HeldValue($0.value)) })
        }
    }

    /// The same text for the same value on both sides: sets and records in sorted order.
    var canonical: String {
        switch self {
        case .scalar(let text): text
        case .sequence(let items): "<<" + items.map(\.canonical).joined(separator: ",") + ">>"
        case .set(let items): "{" + items.map(\.canonical).sorted().joined(separator: ",") + "}"
        case .record(let fields): "[" + fields.map { "\($0.0)|->\($0.1.canonical)" }.sorted().joined(separator: ",") + "]"
        case .function(let pairs): "(" + pairs.map { "\($0.0.canonical):>\($0.1.canonical)" }.sorted().joined(separator: "@@") + ")"
        }
    }
    var description: String { canonical }
}

struct HeldValueParser {
    struct Malformed: Error, CustomStringConvertible { let description: String }
    let text: [Character]
    var at = 0
    init(text: String) { self.text = Array(text) }

    mutating func topLevel() throws -> [(String, HeldValue)] {
        var result: [(String, HeldValue)] = []
        while at < text.count {
            let name = identifier()
            try expect("=")
            result.append((name, try value()))
            if at < text.count { try expect(",") }
        }
        return result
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
    private mutating func list(until close: String) throws -> [HeldValue] {
        var items: [HeldValue] = []
        if peek(close) { at += close.count; return items }
        while true {
            items.append(try value())
            if peek(close) { at += close.count; return items }
            try expect(",")
        }
    }
    mutating func value() throws -> HeldValue {
        if peek("<<") { at += 2; return .sequence(try list(until: ">>")) }
        if peek("{") { at += 1; return .set(try list(until: "}")) }
        if peek("[") {
            at += 1
            var fields: [(String, HeldValue)] = []
            while true {
                let name = identifier()
                try expect("|->")
                fields.append((name, try value()))
                if peek("]") { at += 1; return .record(fields) }
                try expect(",")
            }
        }
        if peek("(") {
            at += 1
            var pairs: [(HeldValue, HeldValue)] = []
            while true {
                let key = try value()
                try expect(":>")
                pairs.append((key, try value()))
                if peek(")") { at += 1; return .function(pairs) }
                try expect("@@")
            }
        }
        if peek("\"") {
            let start = at
            at += 1
            while at < text.count, text[at] != "\"" { at += 1 }
            at += 1
            return .scalar(String(text[start..<at]))
        }
        let start = at
        if peek("-") { at += 1 }
        while at < text.count, text[at].isLetter || text[at].isNumber || text[at] == "_" { at += 1 }
        guard at > start else { throw Malformed(description: "no value at \(at) in \(String(text))") }
        return .scalar(String(text[start..<at]))
    }
}
