/// The outputs one path through a step says on its model's own outputs field: those whose case the reader knows,
/// counted by case, and those of any case.
package struct OutputMix: Hashable, Sendable {
    package var any: Int
    package var cases: [Int: Int]

    package init(any: Int = 0, cases: [Int: Int] = [:]) {
        self.any = any
        self.cases = cases.filter { $0.value != 0 }
    }

    package var total: Int { cases.values.reduce(any) { Stmt.reserving($0, rate: $1) } }

    static func + (left: Self, right: Self) -> Self {
        Self(any: Stmt.reserving(left.any, rate: right.any),
             cases: left.cases.merging(right.cases) { Stmt.reserving($0, rate: $1) })
    }

    func scaled(by count: Int) -> Self {
        Self(any: Stmt.reserving(0, rate: any, copies: count),
             cases: cases.mapValues { Stmt.reserving(0, rate: $0, copies: count) })
    }

    /// Whether this path costs at least as much as `other` whatever each case's handler sends. An output of any case
    /// is charged at the dearest case, so a spare one stands in for an output whose case is known.
    func covers(_ other: Self) -> Bool {
        var spare = any - other.any
        for (said, count) in other.cases where count > cases[said, default: 0] {
            spare -= count - cases[said, default: 0]
        }
        return spare >= 0
    }

    /// The same counts in a fixed order, for comparing and for the gate record.
    var flattened: [Int] { [any] + cases.sorted { $0.key < $1.key }.flatMap { [$0.key, $0.value] } }

    init(flattened values: [Int]) {
        var cases: [Int: Int] = [:]
        for index in stride(from: 1, to: values.count - 1, by: 2) { cases[values[index]] = values[index + 1] }
        self.init(any: values.first ?? 0, cases: cases)
    }
}

/// The outputs a step can say, one entry for each of its paths that no other path covers. A holder charges each path
/// at its own handlers and takes the dearest, so two branches that say different outputs are never charged together.
package struct OutputCounts: Hashable, Sendable {
    package private(set) var paths: [OutputMix]

    /// Beyond this many paths, the counts keep only the least single path that covers them all.
    private static let mostPaths = 16

    private init(normalizing candidates: [OutputMix]) {
        var kept: [OutputMix] = []
        let ordered = candidates.sorted { $0.total > $1.total || ($0.total == $1.total && $0.flattened.lexicographicallyPrecedes($1.flattened)) }
        for candidate in ordered where !kept.contains(where: { $0.covers(candidate) }) {
            kept.append(candidate)
        }
        if kept.count > Self.mostPaths { kept = [Self.widest(of: kept)] }
        paths = kept.isEmpty ? [OutputMix()] : kept
    }

    /// One path that says nothing.
    package static let none = Self(normalizing: [])

    /// One output, of the case `said` when the reader knows it.
    package static func one(_ said: Int?) -> Self {
        Self(normalizing: [said.map { OutputMix(cases: [$0: 1]) } ?? OutputMix(any: 1)])
    }

    /// `count` outputs of any case.
    package static func any(_ count: Int) -> Self { Self(normalizing: [OutputMix(any: count)]) }

    package var isNone: Bool { paths.allSatisfy { $0.total == 0 } }

    /// The most outputs any path says.
    package var most: Int { paths.map(\.total).max() ?? 0 }

    /// These outputs, then `next`.
    package func then(_ next: Self) -> Self {
        Self(normalizing: paths.flatMap { first in next.paths.map { first + $0 } })
    }

    /// These outputs or `other`'s, never both.
    package func or(_ other: Self) -> Self { Self(normalizing: paths + other.paths) }

    /// These outputs `count` times over.
    package func repeated(_ count: Int) -> Self {
        if count <= 0 { return .none }
        if paths.count == 1 || count > 4 { return Self(normalizing: [Self.widest(of: paths).scaled(by: count)]) }
        return (1..<count).reduce(self) { said, _ in said.then(self) }
    }

    /// The least single path that covers every path: each count at its largest.
    private static func widest(of paths: [OutputMix]) -> OutputMix {
        paths.reduce(OutputMix()) { widest, path in
            OutputMix(any: max(widest.any, path.any), cases: widest.cases.merging(path.cases, uniquingKeysWith: max))
        }
    }

    var flattened: [[Int]] { paths.map(\.flattened) }

    init(flattened values: [[Int]]) { self.init(normalizing: values.map(OutputMix.init(flattened:))) }
}

/// What a holder's handler adds when it is given one output: the most messages it puts on each queue, and the outputs
/// of the holder's own that it says again, path by path.
package struct ResponseRow: Hashable, Sendable {
    package var queues: [MessageDestination: Int]
    package var outputs: OutputCounts

    package init(queues: [MessageDestination: Int] = [:], outputs: OutputCounts = .none) {
        self.queues = queues
        self.outputs = outputs
    }
}
