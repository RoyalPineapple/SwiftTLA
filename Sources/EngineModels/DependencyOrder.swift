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
/// The model scans the declarations in number order. It takes the first unplaced declaration whose dependencies have all been placed. This preserves declaration order when several declarations are ready at the same time. It records the position in `rank` and appends the declaration to `order`. A rank of zero means unplaced. The actions `scan`, `check`, `place` and `advance` separate the search from this update. Statements within an action run in order, so `place` sets the rank before appending to `order`.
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
///     guard let next ... else {                               -> `check` past the last declaration
///         var current = declarationOrder.first(where: remaining.contains) -> `startCycle`
///         if let start = positions[variable] { cycle = path[start...] + [variable] } -> `enterPath`, `copy`
///         positions[variable] = path.count; path.append(variable)  -> `enterPath`
///         current = declarationOrder.first { remaining.contains($0)
///             && dependencies[variable].contains($0) }         -> `follow`, one dependency a step
@Fair
@TLAModel
package struct DependencyOrder {
    package enum Location: String, CaseIterable, Sendable {
        case scan, finish, check, place, advance, startCycle, enterPath, follow, copy
        case done = "Done"
    }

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
    private(set) package var pc: Location = .scan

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

    @Action mutating func scan() throws {
        try #when(pc == .scan)
        if order.count < count {
            candidate = lowest
            pc = .check
        } else {
            pc = .finish
        }
    }

    @Action mutating func finish() throws {
        try #when(pc == .finish)
        pc = .done
    }

    @Action mutating func check() throws {
        try #when(pc == .check)
        if candidate > count {
            pc = .startCycle
        } else if rank[candidate - 1] == 0
            && (offsets[candidate - 1]..<offsets[candidate])
                .allSatisfy({ position in rank[targets[position] - 1] > 0 }) {
            pc = .place
        } else {
            candidate += 1
            pc = .check
        }
    }

    @Action mutating func place() throws {
        try #when(pc == .place)
        rank[candidate - 1] = order.count + 1
        order.append(candidate)
        pc = .advance
    }

    @Action mutating func advance() throws {
        try #when(pc == .advance)
        if lowest <= count && rank[lowest - 1] > 0 {
            lowest += 1
            pc = .advance
        } else {
            pc = .scan
        }
    }

    @Action mutating func startCycle() throws {
        try #when(pc == .startCycle)
        candidate = lowest
        pc = .enterPath
    }

    @Action mutating func enterPath() throws {
        try #when(pc == .enterPath)
        if onPath[candidate - 1] > 0 {
            cursor = onPath[candidate - 1]
            pc = .copy
        } else {
            onPath[candidate - 1] = path.count + 1
            path.append(candidate)
            edge = offsets[candidate - 1]
            pc = .follow
        }
    }

    @Action mutating func follow() throws {
        try #when(pc == .follow)
        if rank[targets[edge] - 1] > 0 {
            edge += 1
            pc = .follow
        } else {
            candidate = targets[edge]
            pc = .enterPath
        }
    }

    @Action mutating func copy() throws {
        try #when(pc == .copy)
        if cursor <= path.count {
            cycle.append(path[cursor - 1])
            cursor += 1
            pc = .copy
        } else {
            cycle.append(candidate)
            pc = .finish
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws {
        try #when(pc == .done)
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
        pc != .done || (cycle.count == 0 && order.count == count)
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
        pc != .done || cycle.isEmpty || (candidate >= 1 && candidate <= count && onPath[candidate - 1] > 0
            && path.count > 0 && cycle.count == path.count - onPath[candidate - 1] + 2
            && cycle[cycle.count - 1] == candidate
            && (0..<cycle.count - 1).allSatisfy { position in
                cycle[position] == path[onPath[candidate - 1] + position - 1]
            }
            && edge >= offsets[path[path.count - 1] - 1] && edge < offsets[path[path.count - 1]]
            && targets[edge] == candidate
            && (offsets[path[path.count - 1] - 1]..<edge).allSatisfy { earlier in rank[targets[earlier] - 1] > 0 })
    }

    @Temporal var terminates: TemporalProperty { .eventually(pc == .done) }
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
