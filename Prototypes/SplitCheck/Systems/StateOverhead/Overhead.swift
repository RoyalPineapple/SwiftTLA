import Foundation
import SwiftTLA

/// A state space explored by `successors()` from the starts. Each state is its formal projection
/// (`formalProjection(of:)`: the complete state, the fields the TLA+ export declares, hidden ones included), flattened
/// through records to one column per leaf (`kitchenSelfGrill.tag`), each value interned to a number.
struct Explored {
    var columns: [String] = []
    var rows: [[Int32]] = []
    var values: [String] = []
    var starts: Set<Int> = []
    var successors: [Set<Int>] = []
    /// Distinct snapshots: equal to `rows.count` when the formal projection tells every snapshot apart.
    var snapshots = 0

    func value(_ row: Int, _ column: String) -> String {
        guard let at = columns.firstIndex(of: column) else { return "-" }
        let id = rows[row][at]
        return id < 0 ? "-" : values[Int(id)]
    }
}

struct Unfinished: Error, CustomStringConvertible { let description: String }

func explore<M: StateMachine>(_ initial: [M], limit: Int = 500_000) throws -> Explored {
    var result = Explored()
    var columnIndex: [String: Int] = [:]
    var valueIndex: [String: Int32] = [:]
    var index: [M.Snapshot: Int] = [:]
    var rowIndex: Set<[Int32]> = []
    var queue: [M] = []
    func row(_ machine: M) throws -> [Int32] {
        var flat: [String: String] = [:]
        for entry in try machine.formalProjection(of: machine.snapshot).entries {
            flatten(entry.value, path: entry.token.description, into: &flat)
        }
        for name in flat.keys where columnIndex[name] == nil {
            columnIndex[name] = result.columns.count
            result.columns.append(name)
            for at in result.rows.indices { result.rows[at].append(-1) }
        }
        var row = [Int32](repeating: -1, count: result.columns.count)
        for (name, text) in flat {
            let id: Int32
            if let known = valueIndex[text] { id = known } else {
                id = Int32(result.values.count)
                valueIndex[text] = id
                result.values.append(text)
            }
            row[columnIndex[name]!] = id
        }
        return row
    }
    func node(_ machine: M) throws -> Int {
        if let known = index[machine.snapshot] { return known }
        let at = result.rows.count
        index[machine.snapshot] = at
        result.rows.append(try row(machine))
        result.successors.append([])
        queue.append(machine)
        if result.rows.count > limit { throw Unfinished(description: "more than \(limit) states") }
        return at
    }
    for machine in initial { result.starts.insert(try node(machine)) }
    var next = 0
    while next < queue.count {
        let machine = queue[next]
        let from = next
        next += 1
        for (_, successor) in try machine.successors() { result.successors[from].insert(try node(successor)) }
        queue[from] = initial[0]
    }
    result.snapshots = index.count
    for row in result.rows { rowIndex.insert(row) }
    precondition(rowIndex.count == result.rows.count, "the formal projection merges snapshots")
    return result
}

private func flatten(_ value: TLAValue, path: String, into out: inout [String: String]) {
    switch value {
    case .record(let record):
        for field in record.fields { flatten(field.value, path: path + "." + field.name, into: &out) }
    default:
        out[path] = value.description
    }
}

/// What a set of columns adds to a state space, measured by projecting it away.
struct Overhead {
    let label: String
    let columns: [String]
    /// States with the columns kept, and with them projected away.
    let states: Int
    let without: Int
    /// "Same except these columns" is a bisimulation on the rest: every two states that differ only in them have the
    /// same projected successors, so they have the same futures (as seen without the columns) and can be merged.
    let sameFuture: Bool
    /// Classes of states that differ only in the columns, and how many of them have the same projected successors.
    let mergeableClasses: Int
    let splitClasses: Int
    /// Two states that differ only in the columns, with the same future (when there is one).
    let mergedPair: String?
    /// Two states that differ only in the columns, and a projected successor only one of them has.
    let witness: String?
    /// Classes left by the coarsest bisimulation that refines "same except these columns" (partition refinement on
    /// projected successors until stable). `states - bisimilar` states differ only in the columns and have the same
    /// whole future as seen without them: that many states are bookkeeping.
    let bisimilar: Int
    /// Two different states the refinement keeps together (same future), if any.
    let bisimilarPair: String?

    var multiplier: Double { Double(states) / Double(max(without, 1)) }
    var line: String {
        let verdict = states == without ? "never multiplies" : sameFuture ? "SAME FUTURE (bookkeeping)" :
            "\(mergeableClasses) classes same next step, \(splitClasses) differ"
        return "\(label): \(states) -> \(without) (x\(String(format: "%.3f", multiplier))) \(verdict); "
            + "same whole future: \(states - bisimilar) states mergeable (\(bisimilar) bisimulation classes)"
    }
}

func overhead(of columns: [String], label: String? = nil, in space: Explored) -> Overhead {
    let drop = Set(columns.compactMap { space.columns.firstIndex(of: $0) })
    let keep = space.columns.indices.filter { !drop.contains($0) }
    let projected = space.rows.map { row in keep.map { row[$0] } }
    var classOf: [[Int32]: Int] = [:]
    var classes: [[Int]] = []
    for (at, key) in projected.enumerated() {
        if let known = classOf[key] { classes[known].append(at) } else {
            classOf[key] = classes.count
            classes.append([at])
        }
    }
    let projectedClass = projected.map { classOf[$0]! }
    func future(_ at: Int) -> Set<Int> { Set(space.successors[at].map { projectedClass[$0] }) }
    func show(_ at: Int) -> String {
        "{" + columns.filter { space.columns.contains($0) }.map { "\($0)=\(space.value(at, $0))" }
            .joined(separator: ", ") + "}"
    }
    func showRest(_ at: Int) -> String {
        keep.map { space.columns[$0] }.sorted().map { "\($0)=\(space.value(at, $0))" }.joined(separator: " ")
    }
    func showClass(_ id: Int) -> String { showRest(classes[id][0]) }
    var mergeable = 0
    var split = 0
    var mergedPair: String?
    var witness: String?
    for members in classes where members.count > 1 {
        let first = members[0]
        let firstFuture = future(first)
        var same = true
        for other in members.dropFirst() {
            let otherFuture = future(other)
            if firstFuture != otherFuture {
                same = false
                if witness == nil {
                    let only = firstFuture.symmetricDifference(otherFuture).first!
                    let owner = firstFuture.contains(only) ? first : other
                    witness = """
                        #\(first) \(show(first)) and #\(other) \(show(other)), both [\(showRest(first))]; \
                        only #\(owner) steps to [\(showClass(only))]
                        """
                }
            }
        }
        if same {
            mergeable += 1
            if mergedPair == nil {
                mergedPair = "#\(first) \(show(first)) and #\(members[1]) \(show(members[1])), both [\(showRest(first))]; "
                    + "successors \(firstFuture.count) projected, the same for both"
            }
        } else {
            split += 1
        }
    }
    // Partition refinement: start from the projected classes, split by the blocks of the successors, until stable.
    var block = projectedClass
    var count = classes.count
    while true {
        var signatures: [[Int]: Int] = [:]
        var next = [Int](repeating: 0, count: block.count)
        for at in block.indices {
            let signature = [block[at]] + Set(space.successors[at].map { block[$0] }).sorted()
            if let known = signatures[signature] { next[at] = known } else {
                next[at] = signatures.count
                signatures[signature] = signatures.count
            }
        }
        block = next
        if signatures.count == count { break }
        count = signatures.count
    }
    var bisimilarPair: String?
    var firstInBlock: [Int: Int] = [:]
    for at in block.indices {
        if let first = firstInBlock[block[at]] {
            bisimilarPair = "#\(first) \(show(first)) and #\(at) \(show(at)), both [\(showRest(first))]"
            break
        }
        firstInBlock[block[at]] = at
    }
    return Overhead(label: label ?? columns.joined(separator: " + "), columns: columns, states: space.rows.count,
                    without: classes.count, sameFuture: split == 0, mergeableClasses: mergeable, splitClasses: split,
                    mergedPair: mergedPair, witness: witness, bisimilar: count, bisimilarPair: bisimilarPair)
}

/// The kind of state a formal column holds: the author's own stored property, or something the library adds.
enum Source: String, CaseIterable {
    case author = "author state"
    case mailbox = "mailbox (link queue)"
    case outputSlot = "output slot (RequestedEffects)"
    case processPosition = "process position (pc)"
    case awaitedAnswer = "awaited answer / waiting flag"
    case other = "other library state"
}

/// The columns of an author's model are its stored properties under their member path; everything else is the
/// library's. `authorFields` names the authored stored properties as the TLA+ export spells their last part.
func source(of column: String, authorFields: Set<String>) -> Source {
    let base = String(column.prefix { $0 != "." && $0 != "[" })
    if base.contains("_queue_") || base.hasPrefix("_queue") { return .mailbox }
    if base.hasSuffix("RequestedEffects") { return .outputSlot }
    if base.hasSuffix("Pc") || base.contains("Position_") { return .processPosition }
    if base.contains("Process_") { return .awaitedAnswer }
    if authorFields.contains(where: { base.lowercased().hasSuffix($0) }) { return .author }
    return .other
}

struct SystemReport {
    let name: String
    let space: Explored
    let authorFields: Set<String>

    var columnsBySource: [Source: [String]] {
        Dictionary(grouping: space.columns, by: { source(of: $0, authorFields: authorFields) })
    }

    func lines() -> [String] {
        var out: [String] = []
        let groups = columnsBySource
        let library = space.columns.filter { source(of: $0, authorFields: authorFields) != .author }
        let author = overhead(of: library, label: "all library state", in: space)
        out.append("SYSTEM \(name): \(space.rows.count) states (\(space.snapshots) snapshots), "
                   + "\(author.without) distinct author-state projections, library multiplier x"
                   + String(format: "%.2f", author.multiplier))
        out.append("  " + author.line)
        if let pair = author.mergedPair { out.append("    merged: " + pair) }
        if let witness = author.witness { out.append("    differs: " + witness) }
        if let pair = author.bisimilarPair { out.append("    same whole future: " + pair) }
        for column in library.sorted() {
            // What the column adds on top of the author's state alone: author + this column, all other library
            // state projected away.
            let rest = library.filter { $0 != column }
            let alone = overhead(of: rest, label: "author + \(column)", in: space)
            let factor = Double(alone.without) / Double(max(author.without, 1))
            out.append("  over author state: \(column) x" + String(format: "%.3f", factor)
                       + " (\(author.without) -> \(alone.without))")
        }
        for kind in Source.allCases {
            guard let columns = groups[kind], !columns.isEmpty else { continue }
            out.append("  [\(kind.rawValue)] " + columns.sorted().joined(separator: ", "))
            if kind == .author { continue }
            let group = overhead(of: columns, label: "group \(kind.rawValue)", in: space)
            out.append("    " + group.line)
            for column in columns.sorted() {
                let one = overhead(of: [column], in: space)
                out.append("    " + one.line)
                if let pair = one.mergedPair, one.states != one.without { out.append("      merged: " + pair) }
                if let witness = one.witness { out.append("      differs: " + witness) }
                if let pair = one.bisimilarPair { out.append("      same whole future: " + pair) }
                let seen = Set(space.rows.map { $0[space.columns.firstIndex(of: column)!] })
                out.append("      values: " + seen.map { $0 < 0 ? "-" : space.values[Int($0)] }.sorted()
                    .joined(separator: " | "))
            }
        }
        return out
    }
}
