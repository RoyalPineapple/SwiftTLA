// The abstract checker retains a set of pending (level, target, source) observations.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/TLC/TestMCReachability.tla
import SwiftTLA
import SwiftTLAMacros

@Fair
@TLAName("TestMCReachability") @TLAModel
package struct AbstractGraphChecker {
    /// A tree edge from the node that discovered `target`.
    package struct Edge: Hashable, Sendable {
        package let source: Int
        package let target: Int
    }
    package typealias Pending = Triple<Int, Int, Int>

    package let initials: Set<Int>
    package let violations: Set<Int>
    package let graph: [Set<Int>]

    @TLAName("S") private(set) package var s: Set<Int>
    @TLAName("C") private(set) package var c: Set<Int> = []
    private(set) package var successors: Set<Pending> = []
    private(set) package var done: Bool = false
    @TLAName("T") private(set) package var tree: Set<Edge> = []
    private(set) package var counterexample: [Int] = []
    @TLAName("L") private(set) package var levels: [Int: Int] = [:]

    init(initials: Set<Int>, violations: Set<Int>, graph: [Set<Int>]) {
        self.initials = initials
        self.violations = violations
        self.graph = graph
        s = initials
    }

    @TLAName("InitCheck") @Action mutating func initial() throws {
        try #when(!done && successors.isEmpty)
        let node = try #oneOf(s.subtracting(c))
        c.insert(node)
        levels.updateValue(0, forKey: node)
        done = violations.contains(node)
        if violations.contains(node) { counterexample = [node] }
    }

    @TLAName("Explore") @Action mutating func explore() throws {
        try #when(!done && successors.isEmpty && s.isSubset(of: c))
        let node = try #oneOf(s)
        // Node names remain one-based even though Swift arrays start at zero.
        let neighbors = graph[node - 1].subtracting([node])
        let fresh = neighbors.subtracting(c)
        s.remove(node)
        successors = Set(fresh.map { target in Triple(first: Self.level(of: node, in: levels) + 1, second: target, third: node) })
        tree.formUnion(Set(fresh.map { target in Edge(source: node, target: target) }))
        done = neighbors.isEmpty
        if neighbors.isEmpty { counterexample = [node] }
    }

    @TLAName("Each") @Action mutating func each() throws {
        try #when(!done)
        let item = try #oneOf(successors)
        let node = item.second
        successors.remove(item)
        c.insert(node)
        s.insert(node)
        levels.updateValue(item.first, forKey: node)
        done = violations.contains(node)
        if violations.contains(node) { counterexample = [item.third, node] }
    }

    @TLAName("Trc") @Action mutating func trace() throws {
        try #when(done && !counterexample.isEmpty && !initials.contains(counterexample[0]))
        let parent = #choose(from: tree) { edge in edge.target == counterexample[0] }
        counterexample = [parent.source] + counterexample
    }

    /// `L[node]` for a node of `C`. `L` gains a key when `C` gains the node, so its keys are `C` and grow during
    /// a run. Every visited node has a level.
    static func level(of node: Int, in levels: [Int: Int]) -> Int {
        levels[node, default: 0]
    }

    @TLAName("Terminating") @Action mutating func stop() throws { try #when(done) }

    @TLAName("Termination") @Temporal var termination: TemporalProperty {
        .eventually(done || (s.isEmpty && successors.isEmpty))
    }

    @TLAName("Live") @Temporal var live: TemporalProperty {
        .conditional(!violations.isEmpty, then: .eventuallyAlways(!counterexample.isEmpty
            && violations.contains(counterexample[counterexample.count - 1]) && initials.contains(counterexample[0])), else: .always(true))
    }
}
