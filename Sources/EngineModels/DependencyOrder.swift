import SwiftTLA
import SwiftTLAMacros

/// Order declarations so that every dependency is declared before the declaration that needs it. Report the cycle when an order is impossible.
///
/// ## Why the compiler needs this
///
/// The author can write variable initializations in any order. If an initializer for balance reads a starting amount, the starting amount must be computed first. This is a dependency graph. Each declaration is a vertex with edges to the declarations it depends on. A valid order is sometimes called a topological order.
///
/// Declarations have IDs starting at 1 in source order. The dependencies of declaration `d` appear in the Swift array `targets[offsets[d - 1]..<offsets[d]]`, in number order. A declaration may depend on itself. This is a graph input and the model does not read Swift syntax.
///
/// ## How the machine orders declarations
///
/// `placeFirstReady` takes the first unplaced declaration whose dependencies have all been placed. This preserves declaration order when several declarations are ready at the same time. It records the position in `rank`, appends the declaration to `order`, and moves `lowest` to the first declaration still unplaced. A rank of zero means unplaced. The process repeats it until no declaration is ready.
///
/// Then either every declaration is placed, or at least one dependency cycle exists among the rest. `startCycle` tells the two apart. The cycle walk begins at the first unplaced declaration, and `extendPath` follows its first unplaced dependency, repeating until the path reaches a previously visited declaration. `copy` writes out the part of the path from that repeated declaration back to itself. For instance, if A depends on B and B depends on A, the cycle can be [A, B, A].
///
/// ## What the checks establish
///
/// The invariants check the numbered positions, that `order` contains each placed declaration once, that every dependency comes first, that each placed declaration was the first ready declaration, and that `lowest` is the first unplaced declaration. The cycle checks require a walk through the first unplaced dependencies and a reported cycle equal to the suffix closed by the first repetition. A finished run has either a complete order or such a cycle. `terminates` checks that the run ends: the process is weakly fair, and each loop places, enters or copies one of finitely many declarations.
///
/// It replaces the hand-written ordering of variable initializations in `Lowerer`. Each line of
/// that code maps to a step:
///
///     while remaining.isEmpty == false {                      -> `placeFirstReady`, until none is ready
///         declarationOrder.first(where: { remaining.contains($0)
///             && dependencies[$0].isDisjoint(with: remaining) })  -> `placeFirstReady`: `firstReady(from: lowest)`
///         ordered.append(next); remaining.remove(next)        -> `placeFirstReady`: `rank`, `order`
///     guard let next ... else {                               -> `startCycle`: a declaration is left unplaced
///         var current = declarationOrder.first(where: remaining.contains) -> `startCycle`: `lowest`
///         if let start = positions[variable] { cycle = path[start...] + [variable] } -> `extendPath` stops; `copy`
///         positions[variable] = path.count; path.append(variable)  -> `extendPath`
///         current = declarationOrder.first { remaining.contains($0)
///             && dependencies[variable].contains($0) }         -> `extendPath`: `firstUnplacedDependency`
@TLAModel
package struct DependencyOrder {
    package let count: Int
    /// One entry for each declaration and one more: the number of dependencies of earlier declarations.
    package let offsets: [Int]
    package let targets: [Int]

    /// The position of each declaration in `order`, or zero for a declaration not placed.
    private(set) package var rank: [Int]
    /// Each declaration on the cycle walk: its position in `path`, or zero.
    private(set) package var onPath: [Int]
    private(set) package var order: [Int] = []
    /// The first declaration that is not placed, or `count + 1` once every one is.
    private(set) package var lowest: Int = 1
    /// The declaration the cycle walk enters next; zero before the walk.
    private(set) package var candidate: Int = 0
    /// The position in `targets` of the dependency the walk followed last.
    private(set) package var edge: Int = 0
    private(set) package var path: [Int] = []
    /// The position in `path` copied next into `cycle`.
    private(set) package var cursor: Int = 0
    private(set) package var cycle: [Int] = []

    init(count: Int, offsets: [Int], targets: [Int]) {
        self.count = count
        self.offsets = offsets
        self.targets = targets
        rank = Array(repeating: 0, count: count)
        onPath = Array(repeating: 0, count: count)
    }

    // One run of dependencies for each declaration, in declaration order; each run increases.
    @Assumption var validConfiguration: Bool {
        let shape: Bool = count >= 0 && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count
        let ordered: Bool = shape && (0..<count).allSatisfy { number in offsets[number] <= offsets[(number + 1)] }
        let increasing: Bool = ordered && (0..<count).allSatisfy { number in
            let start: Int = offsets[number]
            let end: Int = offsets[number + 1]
            return start == end || (start + 1..<end).allSatisfy { dependency in
                targets[dependency - 1] < targets[dependency]
            }
        }
        return increasing && (0..<targets.count).allSatisfy { dependency in
            targets[dependency] >= 1 && targets[dependency] <= count
        }
    }

    /// Whether declaration `number` is unplaced and everything it depends on is placed.
    func isReady(_ number: Int) -> Bool {
        rank[number - 1] == 0 && (offsets[number - 1]..<offsets[number]).allSatisfy { dependency in
            rank[targets[dependency] - 1] > 0
        }
    }

    /// The first ready declaration from `number` on, or `count + 1` when none is.
    func firstReady(from number: Int) -> Int {
        number == count + 1 || isReady(number) ? number : firstReady(from: number + 1)
    }

    /// The first unplaced declaration from `number` on, or `count + 1` when every one is placed.
    func firstUnplaced(from number: Int) -> Int {
        number == count + 1 || rank[number - 1] == 0 ? number : firstUnplaced(from: number + 1)
    }

    /// The position in `targets` of the first unplaced dependency from position `dependency` on. The walk asks
    /// only of an unplaced declaration while none is ready, so one is found before the end of `targets`.
    func firstUnplacedDependency(from dependency: Int) -> Int {
        dependency == targets.count || rank[targets[dependency] - 1] == 0 ? dependency
            : firstUnplacedDependency(from: dependency + 1)
    }

    /// Places the first ready declaration until none is ready. If some are left unplaced, walks the first
    /// unplaced dependencies from the first unplaced declaration until one repeats, and copies the cycle.
    @Process private static func run() async throws {
        while try await placeFirstReady() {}
        if try await startCycle() {
            while try await extendPath() {}
            while try await copy() {}
        }
    }

    /// Places the first ready declaration and moves `lowest` to the first one still unplaced. False when no
    /// declaration is ready.
    @Step private mutating func placeFirstReady() -> Bool {
        let ready = firstReady(from: lowest)
        if ready > count {
            return false
        }
        rank[ready - 1] = order.count + 1
        order.append(ready)
        lowest = firstUnplaced(from: lowest)
        return true
    }

    /// Whether a declaration is left unplaced, and so on a cycle or behind one; the walk then starts at `lowest`.
    @Step private mutating func startCycle() -> Bool {
        if order.count == count {
            return false
        }
        candidate = lowest
        return true
    }

    /// Puts the candidate on the path and makes its first unplaced dependency the next candidate. False when the
    /// candidate is on the path already: the cycle starts there.
    @Step private mutating func extendPath() -> Bool {
        if onPath[candidate - 1] > 0 {
            cursor = onPath[candidate - 1]
            return false
        }
        onPath[candidate - 1] = path.count + 1
        path.append(candidate)
        edge = firstUnplacedDependency(from: offsets[candidate - 1])
        candidate = targets[edge]
        return true
    }

    /// Copies the next declaration of the path into `cycle`, then closes it with the candidate.
    @Step private mutating func copy() -> Bool {
        if cursor <= path.count {
            cycle.append(path[cursor - 1])
            cursor += 1
            return true
        }
        cycle.append(candidate)
        return false
    }

    @Invariant var cursorsStayInRange: Bool {
        rank.count == count && onPath.count == count
            && lowest >= 1 && lowest <= count + 1
            && candidate >= 0 && candidate <= count
            && order.count <= count
            && path.count <= count && cycle.count <= count + 1
    }

    // Each placed declaration is in the order once, at its rank.
    @Invariant var orderHoldsEachPlacedDeclarationOnce: Bool {
        (0..<order.count).allSatisfy { slot in
            rank[order[slot] - 1] == (slot + 1)
        }
        && (0..<count).allSatisfy { number in
            rank[number] >= 0 && rank[number] <= order.count
                && (rank[number] == 0 || order[rank[number] - 1] == number + 1)
        }
    }

    // Everything a declaration depends on comes before it.
    @Invariant var everyDependencyComesFirst: Bool {
        (0..<order.count).allSatisfy { slot in
            (offsets[order[slot] - 1]..<offsets[order[slot]]).allSatisfy { edge in
                rank[targets[edge] - 1] > 0 && rank[targets[edge] - 1] < (slot + 1)
            }
        }
    }

    // The tie-break: no earlier declaration was ready when a later one was placed.
    @Invariant var eachPlacedDeclarationIsTheFirstReadyOne: Bool {
        (0..<order.count).allSatisfy { index in
            let placed = order[index]
            return (0..<placed - 1).allSatisfy { earlier in
                let earlierRank = rank[earlier]
                return (earlierRank > 0 && earlierRank <= index)
                    || !(offsets[earlier]..<offsets[earlier + 1]).allSatisfy { edge in
                        let dependencyRank = rank[targets[edge] - 1]
                        return dependencyRank > 0 && dependencyRank <= index
                    }
            }
        }
    }

    // `lowest` is the first unplaced declaration: every one before it is placed, and it is not.
    @Invariant var lowestIsTheFirstUnplacedDeclaration: Bool {
        (1..<lowest).allSatisfy { number in rank[number - 1] > 0 }
            && (lowest == count + 1 || rank[lowest - 1] == 0)
    }

    // The walk starts at the first unplaced declaration and each next declaration is the first
    // unplaced dependency of the one before. It only starts when no declaration is ready.
    @Invariant var pathFollowsTheFirstUnplacedDependency: Bool {
        path.count == 0 || (
            path[0] == lowest
                && (0..<count).allSatisfy { number in
                    rank[number] > 0
                        || !(offsets[number]..<offsets[(number + 1)])
                            .allSatisfy { edge in rank[targets[edge] - 1] > 0 }
                }
                && (0..<path.count).allSatisfy { slot in
                    rank[path[slot] - 1] == 0 && onPath[path[slot] - 1] == (slot + 1)
                }
                && (1..<path.count).allSatisfy { slot in
                    let previous: Int = path[slot - 1]
                    return (offsets[previous - 1]..<offsets[previous]).contains { edge in
                        targets[edge] == path[slot]
                            && (offsets[previous - 1] + 1..<(edge + 1))
                                .allSatisfy { before in rank[targets[before - 1] - 1] > 0 }
                    }
                }
        )
    }

    // A finished run placed every declaration, or found a cycle of unplaced declarations: it
    // starts and ends at the same one, and each next one is a dependency of the one before.
    @Invariant var finishedRunHasAnOrderOrACycle: Bool {
        position != .finished || (cycle.count == 0 && order.count == count)
            || (cycle.count >= 2 && order.count < count
                && cycle[0] == cycle[cycle.count - 1]
                && (0..<cycle.count).allSatisfy { slot in
                    rank[cycle[slot] - 1] == 0
                }
                && (1..<cycle.count).allSatisfy { slot in
                    (offsets[cycle[slot - 1] - 1]..<offsets[cycle[slot - 1]]).contains { edge in
                        targets[edge] == cycle[slot]
                    }
                })
    }

    // The cycle is the suffix of the path from the first declaration the walk met twice, closed by the
    // dependency the walk followed last, which is the first unplaced one of the path's last declaration.
    @Invariant var cycleIsFirstRepeatedPathSuffix: Bool {
        if position != .finished || cycle.isEmpty { return true }
        guard candidate >= 1 && candidate <= count else { return false }
        let first: Int = onPath[candidate - 1]
        guard first > 0 && path.count > 0 && cycle.count == path.count - first + 2 else { return false }
        let suffix: Bool = cycle[cycle.count - 1] == candidate
            && (0..<cycle.count - 1).allSatisfy { slot in cycle[slot] == path[first + slot - 1] }
        guard suffix else { return false }
        let last: Int = path[path.count - 1]
        let closes: Bool = edge >= offsets[last - 1] && edge < offsets[last] && targets[edge] == candidate
        return closes && (offsets[last - 1]..<edge).allSatisfy { earlier in rank[targets[earlier] - 1] > 0 }
    }

    @Temporal var terminates: TemporalProperty { .eventually(position == .finished) }
}

extension DependencyOrder.Configuration {
    /// Declarations numbered from one: `dependencies[d - 1]` lists what declaration `d` depends on, in
    /// increasing order.
    package init(dependencies: [[Int]]) {
        self.init(count: dependencies.count,
                  offsets: dependencies.reduce(into: [0]) { $0.append($0[$0.count - 1] + $1.count) },
                  targets: Array(dependencies.joined()))
    }

    /// A step limit no run reaches. `placeFirstReady` runs once for each declaration and once more, and
    /// `startCycle` once. The walk enters each declaration at most once, then stops on a repeat, and `copy`
    /// takes a step for each declaration on the path and one to close the cycle.
    package var stepBound: Int { 3 * count + 5 }
}
