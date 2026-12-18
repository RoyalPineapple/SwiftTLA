import SwiftTLA
import SwiftTLAMacros

/// An order of numbered declarations in which each one comes after everything it depends on, or the
/// cycle that makes such an order impossible.
///
/// Declarations are numbered from one in declaration order. The dependencies of declaration `d` are
/// positions `offsets[d] + 1` through `offsets[d + 1]` of `targets`, in increasing order. A declaration
/// may depend on itself.
///
/// The order is the one a first-ready scan gives: the next declaration is always the first one, in
/// declaration order, that is not placed yet and whose dependencies are all placed. When no
/// declaration is ready, the cycle starts at the first declaration that is not placed, follows each
/// time the first dependency that is not placed, and ends at the first declaration the walk meets twice.
///
/// The statements of a step run in order, and each reads what the ones before it wrote: `place` sets
/// the rank before it appends to `order`.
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

    @Action("scan") mutating func scan() throws {
        try require(pc == .scan)
        if order.count < count {
            candidate = lowest
            pc = .check
        } else {
            pc = .finish
        }
    }

    @Action("finish") mutating func finish() throws {
        try require(pc == .finish)
        pc = .done
    }

    @Action("check") mutating func check() throws {
        try require(pc == .check)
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

    @Action("place") mutating func place() throws {
        try require(pc == .place)
        rank[candidate - 1] = order.count + 1
        order.append(candidate)
        pc = .advance
    }

    @Action("advance") mutating func advance() throws {
        try require(pc == .advance)
        if lowest <= count && rank[lowest - 1] > 0 {
            lowest += 1
            pc = .advance
        } else {
            pc = .scan
        }
    }

    @Action("startCycle") mutating func startCycle() throws {
        try require(pc == .startCycle)
        candidate = lowest
        pc = .enterPath
    }

    @Action("enterPath") mutating func enterPath() throws {
        try require(pc == .enterPath)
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

    @Action("follow") mutating func follow() throws {
        try require(pc == .follow)
        if rank[targets[edge] - 1] > 0 {
            edge += 1
            pc = .follow
        } else {
            candidate = targets[edge]
            pc = .enterPath
        }
    }

    @Action("copy") mutating func copy() throws {
        try require(pc == .copy)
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
    @Action("Terminating") mutating func Terminating() throws {
        try require(pc == .done)
    }

    @Invariant("cursorsStayInRange") var cursorsStayInRange: Bool {
        rank.count == count && onPath.count == count
            && lowest >= 1 && lowest <= count + 1
            && candidate >= 0 && candidate <= count + 1
            && order.count <= count
            && path.count <= count && cycle.count <= count + 1
    }

    // Each placed declaration is in the order once, at its rank.
    @Invariant("orderHoldsEachPlacedDeclarationOnce") var orderHoldsEachPlacedDeclarationOnce: Bool {
        (0..<order.count).allSatisfy { position in
            rank[order[position] - 1] == (position + 1)
        }
        && (0..<count).allSatisfy { number in
            rank[number] >= 0 && rank[number] <= order.count
        }
    }

    // Everything a declaration depends on comes before it.
    @Invariant("everyDependencyComesFirst") var everyDependencyComesFirst: Bool {
        (0..<order.count).allSatisfy { position in
            (offsets[order[position] - 1]..<offsets[order[position]]).allSatisfy { edge in
                rank[targets[edge] - 1] > 0 && rank[targets[edge] - 1] < (position + 1)
            }
        }
    }

    // The tie-break: no earlier declaration was ready when a later one was placed.
    @Invariant("eachPlacedDeclarationIsTheFirstReadyOne") var eachPlacedDeclarationIsTheFirstReadyOne: Bool {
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
    @Invariant("everyDeclarationBeforeLowestIsPlaced") var everyDeclarationBeforeLowestIsPlaced: Bool {
        (1..<lowest).allSatisfy { number in rank[number - 1] > 0 }
    }

    // The walk starts at the first unplaced declaration and each next declaration is the first
    // unplaced dependency of the one before. It only starts when no declaration is ready.
    @Invariant("pathFollowsTheFirstUnplacedDependency") var pathFollowsTheFirstUnplacedDependency: Bool {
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
    @Invariant("finishedRunHasAnOrderOrACycle") var finishedRunHasAnOrderOrACycle: Bool {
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

    @Temporal("terminates") var terminates: TemporalProperty { .eventually(pc == .done) }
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
