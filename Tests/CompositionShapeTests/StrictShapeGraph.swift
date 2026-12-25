import SwiftTLA

/// A stricter form of a shape's graph than `ShapeGraph`, for holding the composer to TLC.
///
/// `ShapeGraph` compares unlabelled edges and drops copy ids: a composer that takes the wrong step, or delivers to the
/// wrong copy, can still match. Here:
/// - each edge keeps its label: the action's or step's name as the export spells it (`add`, `ms_receive`,
///   `p_memberSaid`). The composer writes the same names. TLC's held graphs (Tests/Fixtures/CompositionShapes) record no
///   arguments (the bridge writes only `Action.getName()`), so arguments are compared through the states they lead
///   to, which name every copy by its id;
/// - each value keeps the ids of the copies it sits in (`rung[M_NNN1]=TRUE`), and values that hold ids keep them
///   (`heard={M_NNN1}`, a return address's `copy |-> M_PNA2`);
/// - each queue keeps its name (the last role and `inbox` or `outbox`) and, at `.contents`, its messages; at
///   `.lengths`, only how many.
///
/// Two graphs match when one bijection of the copy ids, for each model type, followed by a renaming of the states,
/// takes one to the other edge for edge and label for label, keeping which states are starts.
struct StrictShapeGraph {
    enum Detail: String, CaseIterable { case contents, lengths }

    struct Edge: Hashable { let from: Int, label: String, to: Int }

    var states: [[String]]
    var starts: Set<Int>
    var edges: Set<Edge>
    /// Every copy id that keys a value, as written (`M_NNN1`).
    var ids: Set<String>

    // MARK: TLC's held graph

    init(held lines: Set<String>, detail: Detail) throws {
        var index: [String: Int] = [:]
        states = []
        starts = []
        edges = []
        ids = []
        func node(_ text: String) throws -> Int {
            if let known = index[text] { return known }
            index[text] = states.count
            var parser = HeldValueParser(text: text)
            var found: [String] = []
            for (name, value) in try parser.topLevel() { Self.collect(value, named: name, in: [], detail, &found, &ids) }
            states.append(found.sorted())
            return states.count - 1
        }
        for line in lines.sorted() {
            if let arrow = line.range(of: " -"), let tail = line.range(of: "-> ", range: arrow.upperBound..<line.endIndex) {
                let label = String(line[arrow.upperBound..<tail.lowerBound])
                edges.insert(Edge(from: try node(String(line[..<arrow.lowerBound])), label: label,
                                  to: try node(String(line[tail.upperBound...]))))
            } else {
                starts.insert(try node(line))
            }
        }
    }

    // MARK: The composer's graph

    init(composed records: [TLARecord], starts: Set<Int>, edges: [(from: Int, step: String, to: Int)], detail: Detail) {
        var ids: Set<String> = []
        states = records.map { record in
            var found: [String] = []
            for field in record.fields { Self.collect(HeldValue(field.value), named: field.name, in: [], detail, &found, &ids) }
            return found.sorted()
        }
        self.starts = starts
        self.edges = Set(edges.map { Edge(from: $0.from, label: Self.name(of: $0.step), to: $0.to) })
        self.ids = ids
    }

    init(states: [[String]], starts: Set<Int>, edges: Set<Edge>, ids: Set<String>) {
        self.states = states
        self.starts = starts
        self.edges = edges
        self.ids = ids
    }

    /// A step's name without any arguments the composer writes after it.
    static func name(of step: String) -> String {
        String(step.prefix { $0 != "(" && $0 != " " })
    }

    private static func collect(_ value: HeldValue, named name: String, in copies: [String], _ detail: Detail,
                                _ found: inout [String], _ ids: inout Set<String>) {
        let at = copies.isEmpty ? "" : "[" + copies.joined(separator: ",") + "]"
        if name.hasSuffix("_inbox") || name.hasSuffix("_outbox") {
            // `p_ms_inbox` in one layout is `ms_inbox` inside `p` in another: keep the last role and the side.
            let queue = name.split(separator: "_").suffix(2).joined(separator: "_")
            switch value {
            case .sequence(let items):
                guard !items.isEmpty else { return }
                let shown = detail == .contents ? items.map(\.canonical).joined(separator: ",") : "\(items.count)"
                found.append("\(queue)\(at)=\(shown)")
            case .function(let pairs):
                for (key, items) in pairs { collect(items, named: name, in: copies + [idKey(key, &ids)], detail, &found, &ids) }
            default: found.append("\(queue)\(at)=?\(value.canonical)")
            }
            return
        }
        switch value {
        case .record(let fields):
            for (field, inner) in fields { collect(inner, named: field, in: copies, detail, &found, &ids) }
        case .function(let pairs) where !pairs.isEmpty && pairs.allSatisfy({ isID($0.0) }):
            for (key, inner) in pairs { collect(inner, named: name, in: copies + [idKey(key, &ids)], detail, &found, &ids) }
        default:
            if ShapeGraph.authorFields.contains(name) { found.append("\(name)\(at)=\(value.canonical)") }
        }
    }

    private static func isID(_ key: HeldValue) -> Bool {
        guard case .scalar(let text) = key else { return false }
        return idType(text) != nil
    }

    private static func idKey(_ key: HeldValue, _ ids: inout Set<String>) -> String {
        let text = key.canonical
        if idType(text) != nil { ids.insert(text) }
        return text
    }

    /// `M_NNN` for `M_NNN2`: a model value the export makes for a copy id, a type name and a number.
    static func idType(_ token: String) -> String? {
        guard let first = token.first, first.isLetter, first.isUppercase else { return nil }
        let digits = token.reversed().prefix { $0.isNumber }.count
        guard digits > 0, digits < token.count else { return nil }
        let type = String(token.dropLast(digits))
        return type.last.map { $0.isLetter || $0 == "_" } == true ? type : nil
    }

    // MARK: Comparison

    /// Why `self` (the composer's graph) is not `other` (TLC's) under any bijection of copy ids, or nil when it is.
    func mismatch(with other: StrictShapeGraph) -> String? {
        if states.count != other.states.count { return "states \(states.count) vs \(other.states.count)" }
        if edges.count != other.edges.count { return "labelled edges \(edges.count) vs \(other.edges.count)" }
        let labels = Set(edges.map(\.label)), theirLabels = Set(other.edges.map(\.label))
        if labels != theirLabels {
            return "labels only composer \(labels.subtracting(theirLabels).sorted()), only TLC \(theirLabels.subtracting(labels).sorted())"
        }
        if ids != other.ids { return "copy ids \(ids.sorted()) vs \(other.ids.sorted())" }
        for renaming in Self.renamings(of: ids) {
            let renamed = self.renamed(renaming)
            if renamed.isIsomorphic(to: other) { return nil }
        }
        let mine = Set(states.map { $0.joined(separator: " ") }), theirs = Set(other.states.map { $0.joined(separator: " ") })
        if let only = theirs.subtracting(mine).sorted().first {
            let near = mine.subtracting(theirs).min { Self.distance($0, only) < Self.distance($1, only) } ?? "none"
            return "no bijection of ids; e.g. only TLC has state \(only); the composer's nearest is \(near)"
        }
        return "no bijection of ids and states keeps every labelled edge"
    }

    /// How many entries two observed states do not share.
    private static func distance(_ a: String, _ b: String) -> Int {
        let left = Set(a.split(separator: " ")), right = Set(b.split(separator: " "))
        return left.symmetricDifference(right).count
    }

    /// Every bijection of `ids` that keeps each id's type, the identity first.
    static func renamings(of ids: Set<String>) -> [[String: String]] {
        let byType = Dictionary(grouping: ids.sorted()) { idType($0)! }
        var result: [[String: String]] = [[:]]
        for (_, members) in byType.sorted(by: { $0.key < $1.key }) {
            var next: [[String: String]] = []
            for permutation in permutations(members) {
                for partial in result {
                    next.append(partial.merging(zip(members, permutation).map { ($0, $1) }) { $1 })
                }
            }
            result = next
        }
        return result
    }

    private static func permutations(_ items: [String]) -> [[String]] {
        guard items.count > 1 else { return [items] }
        return items.indices.flatMap { index -> [[String]] in
            var rest = items
            let head = rest.remove(at: index)
            return permutations(rest).map { [head] + $0 }
        }
    }

    /// The graph with each id token renamed.
    func renamed(_ renaming: [String: String]) -> StrictShapeGraph {
        guard renaming.contains(where: { $0.key != $0.value }) else { return self }
        func rename(_ text: String) -> String {
            var result = ""
            var token = ""
            func flush() {
                result += renaming[token] ?? token
                token = ""
            }
            for character in text {
                if character.isLetter || character.isNumber || character == "_" { token.append(character) } else {
                    flush()
                    result.append(character)
                }
            }
            flush()
            return result
        }
        return StrictShapeGraph(states: states.map { $0.map(rename).sorted() }, starts: starts,
                                edges: Set(edges.map { Edge(from: $0.from, label: rename($0.label), to: $0.to) }),
                                ids: Set(ids.map(rename)))
    }

    /// Whether a renaming of the states takes `self` to `other`, keeping observations, starts and labelled edges.
    func isIsomorphic(to other: StrictShapeGraph) -> Bool {
        guard states.count == other.states.count, starts.count == other.starts.count, edges.count == other.edges.count
        else { return false }
        let (mine, theirs) = Self.refine(self, other)
        guard mine.sorted() == theirs.sorted() else { return false }
        let outgoing = Self.adjacent(self, forward: true), incoming = Self.adjacent(self, forward: false)
        let theirOut = Set(other.edges)
        var mapping = Array(repeating: -1, count: states.count)
        var used = Array(repeating: false, count: states.count)
        let order = (0..<states.count).sorted { mine[$0] < mine[$1] }
        func consistent(_ a: Int, _ b: Int) -> Bool {
            for (label, next) in outgoing[a] {
                let target = next == a ? b : mapping[next]
                if target >= 0, !theirOut.contains(Edge(from: b, label: label, to: target)) { return false }
            }
            for (label, previous) in incoming[a] where previous != a {
                let source = mapping[previous]
                if source >= 0, !theirOut.contains(Edge(from: source, label: label, to: b)) { return false }
            }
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

    private static func adjacent(_ graph: StrictShapeGraph, forward: Bool) -> [[(String, Int)]] {
        var result = Array(repeating: [(String, Int)](), count: graph.states.count)
        for edge in graph.edges {
            if forward { result[edge.from].append((edge.label, edge.to)) } else { result[edge.to].append((edge.label, edge.from)) }
        }
        return result
    }

    /// Colour refinement over both graphs at once, with each neighbour's colour paired with the edge's label.
    private static func refine(_ a: StrictShapeGraph, _ b: StrictShapeGraph) -> ([Int], [Int]) {
        let graphs = [a, b]
        let outs = graphs.map { adjacent($0, forward: true) }, ins = graphs.map { adjacent($0, forward: false) }
        var colours = graphs.map { graph in
            graph.states.indices.map { "\(graph.starts.contains($0))|" + graph.states[$0].joined(separator: ",") }
        }
        while true {
            let palette = Array(Set(colours.flatMap { $0 })).sorted()
            let number = Dictionary(uniqueKeysWithValues: palette.enumerated().map { ($1, $0) })
            let numbered = colours.map { $0.map { number[$0]! } }
            let refined = graphs.indices.map { side in
                graphs[side].states.indices.map { (node: Int) -> String in
                    let after = outs[side][node].map { "\($0.0)>\(numbered[side][$0.1])" }.sorted()
                    let before = ins[side][node].map { "\($0.0)<\(numbered[side][$0.1])" }.sorted()
                    return "\(numbered[side][node]);\(after);\(before)"
                }
            }
            if Set(refined.flatMap { $0 }).count == palette.count { return (numbered[0], numbered[1]) }
            colours = refined
        }
    }
}
