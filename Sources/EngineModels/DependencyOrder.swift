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
/// The model scans the declarations in number order. It takes the first unplaced declaration whose dependencies have all been placed. This preserves declaration order when several declarations are ready at the same time. It records the position in `rank` and appends the declaration to `order`. A rank of zero means unplaced. The steps `scan`, `check`, `place` and `advance` separate the search from this update. Statements within a step run in order, so `place` sets the rank before appending to `order`.
///
/// If no declaration is ready, at least one dependency cycle exists. The cycle search begins at the first unplaced declaration and follows its first unplaced dependency, repeating until the path reaches a previously visited declaration. The result is the part of the path from that repeated declaration back to itself. For instance, if A depends on B and B depends on A, the cycle can be [A, B, A].
///
/// ## What the checks establish
///
/// The invariants check the numbered positions, that `order` contains each placed declaration once, that every dependency comes first, and that each selected declaration was the first ready declaration. The cycle checks require a walk through the first unplaced dependencies and a reported cycle equal to the suffix closed by the first repetition. A finished run has either a complete order or such a cycle. `terminates` checks that the finite scan or cycle search eventually ends under the model's fairness assumption.
///
/// It replaces the hand-written ordering of variable initializations in `Lowerer`. Each line of
/// that code maps to a step:
///
///     while remaining.isEmpty == false {                      -> `scan` (`lowest` skips placed ones)
///         declarationOrder.first(where: { remaining.contains($0)
///             && dependencies[$0].isDisjoint(with: remaining) })  -> `check`, one candidate a step
///         ordered.append(next); remaining.remove(next)        -> `place`, then `advance`
///     guard let next ... else {                               -> `place` finds `check` went past the last
///         var current = declarationOrder.first(where: remaining.contains) -> `place` returns false
///         if let start = positions[variable] { cycle = path[start...] + [variable] } -> `enterPath`, `copy`
///         positions[variable] = path.count; path.append(variable)  -> `enterPath`
///         current = declarationOrder.first { remaining.contains($0)
///             && dependencies[variable].contains($0) }         -> `follow`, one dependency a step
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
    /// The first declaration that is not placed, or `count + 1`, after each `advance`.
    private(set) package var lowest: Int = 1
    /// The declaration being looked at.
    private(set) package var candidate: Int = 0
    /// The position in `targets` of the dependency read last.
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
        count >= 0 && offsets.count == count + 1
            && offsets[0] == 0 && offsets[count] == targets.count
            && (0..<count).allSatisfy { number in
                offsets[number] <= offsets[(number + 1)]
                    && (offsets[number] == offsets[(number + 1)]
                        || (offsets[number] + 1..<offsets[(number + 1)]).allSatisfy { position in
                            targets[position - 1] < targets[position]
                        })
            }
            && (0..<targets.count).allSatisfy { position in
                targets[position] >= 1 && targets[position] <= count
            }
    }

    /// Places the first ready declaration until every one is placed. When none is ready, walks the first
    /// unplaced dependencies from the first unplaced declaration until one repeats, and copies the cycle.
    @Process private static func run() async throws {
        while try await scan() {
            while try await check() {}
            guard try await place() else {
                while try await enterPath() {
                    while try await follow() {}
                }
                while try await copy() {}
                return
            }
            while try await advance() {}
        }
    }

    /// Whether a declaration is left to place; it looks first at `lowest`.
    @Step private mutating func scan() -> Bool {
        if order.count < count {
            candidate = lowest
            return true
        }
        return false
    }

    /// Moves past a candidate that is placed or not ready. False at a ready one or past the last.
    @Step private mutating func check() -> Bool {
        if candidate <= count
            && (rank[candidate - 1] > 0
                || !(offsets[candidate - 1]..<offsets[candidate])
                    .allSatisfy({ position in rank[targets[position] - 1] > 0 })) {
            candidate += 1
            return true
        }
        return false
    }

    /// Places the ready candidate. With none ready, starts the cycle walk at `lowest` and returns false.
    @Step private mutating func place() -> Bool {
        if candidate > count {
            candidate = lowest
            return false
        }
        rank[candidate - 1] = order.count + 1
        order.append(candidate)
        return true
    }

    /// Moves `lowest` past one placed declaration.
    @Step private mutating func advance() -> Bool {
        if lowest <= count && rank[lowest - 1] > 0 {
            lowest += 1
            return true
        }
        return false
    }

    /// Puts the candidate on the path. False when it is on the path already: the cycle starts there.
    @Step private mutating func enterPath() -> Bool {
        if onPath[candidate - 1] > 0 {
            cursor = onPath[candidate - 1]
            return false
        }
        onPath[candidate - 1] = path.count + 1
        path.append(candidate)
        edge = offsets[candidate - 1]
        return true
    }

    /// Moves past a placed dependency. False at the first unplaced one, the next candidate.
    @Step private mutating func follow() -> Bool {
        if rank[targets[edge] - 1] > 0 {
            edge += 1
            return true
        }
        candidate = targets[edge]
        return false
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
            && candidate >= 0 && candidate <= count + 1
            && order.count <= count
            && path.count <= count && cycle.count <= count + 1
    }

    // Each placed declaration is in the order once, at its rank.
    @Invariant var orderHoldsEachPlacedDeclarationOnce: Bool {
        (0..<order.count).allSatisfy { position in
            rank[order[position] - 1] == (position + 1)
        }
        && (0..<count).allSatisfy { number in
            rank[number] >= 0 && rank[number] <= order.count
                && (rank[number] == 0 || order[rank[number] - 1] == number + 1)
        }
    }

    // Everything a declaration depends on comes before it.
    @Invariant var everyDependencyComesFirst: Bool {
        (0..<order.count).allSatisfy { position in
            (offsets[order[position] - 1]..<offsets[order[position]]).allSatisfy { edge in
                rank[targets[edge] - 1] > 0 && rank[targets[edge] - 1] < (position + 1)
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

    // Every declaration before `lowest` is placed. `place` can place `lowest` itself; `advance`
    // then moves past it before the next `scan` reads it.
    @Invariant var everyDeclarationBeforeLowestIsPlaced: Bool {
        (1..<lowest).allSatisfy { number in rank[number - 1] > 0 }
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
                && (0..<path.count).allSatisfy { position in
                    rank[path[position] - 1] == 0 && onPath[path[position] - 1] == (position + 1)
                }
                && (1..<path.count).allSatisfy { position in
                    (offsets[path[position - 1] - 1]..<offsets[path[position - 1]]).contains { edge in
                        targets[edge] == path[position]
                            && (offsets[path[position - 1] - 1] + 1..<(edge + 1))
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
                && (0..<cycle.count).allSatisfy { position in
                    rank[cycle[position] - 1] == 0
                }
                && (1..<cycle.count).allSatisfy { position in
                    (offsets[cycle[position - 1] - 1]..<offsets[cycle[position - 1]]).contains { edge in
                        targets[edge] == cycle[position]
                    }
                })
    }

    @Invariant var cycleIsFirstRepeatedPathSuffix: Bool {
        position != .finished || cycle.isEmpty || (candidate >= 1 && candidate <= count && onPath[candidate - 1] > 0
            && path.count > 0 && cycle.count == path.count - onPath[candidate - 1] + 2
            && cycle[cycle.count - 1] == candidate
            && (0..<cycle.count - 1).allSatisfy { position in
                cycle[position] == path[onPath[candidate - 1] + position - 1]
            }
            && edge >= offsets[path[path.count - 1] - 1] && edge < offsets[path[path.count - 1]]
            && targets[edge] == candidate
            && (offsets[path[path.count - 1] - 1]..<edge).allSatisfy { earlier in rank[targets[earlier] - 1] > 0 })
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

    /// A step limit no run reaches. Each placement takes a `scan`, a `check` for each declaration from
    /// `lowest` on, a `place` and an `advance` for each declaration it moves past. A run that finds no
    /// ready declaration takes a `check` for each declaration, and the cycle walk a step for each
    /// declaration and each dependency, and a `copy` for each declaration.
    package var stepBound: Int { (count + 4) * (count + 4) + 2 * targets.count + 8 }
}
