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
@TLAModel
package enum DependencyOrder {
    package struct Configuration: Sendable {
        package let count: Int
        /// One entry for each declaration and one more: the number of dependencies of earlier declarations.
        package let offsets: [Int]
        package let targets: [Int]
    }

    package struct State {
        /// The position of each declaration in `order`, or zero for a declaration not placed.
        package var rank: [Int]
        /// Each declaration on the cycle walk: its position in `path`, or zero.
        package var onPath: [Int]
        package var order: [Int] = []
        /// The first declaration that is not placed, or `count + 1`, after each `advance`.
        package var lowest: Int = 1
        /// The declaration being looked at.
        package var candidate: Int = 0
        /// The position in `targets` of the dependency read last.
        package var edge: Int = 0
        package var path: [Int] = []
        /// The position in `path` copied next into `cycle`.
        package var cursor: Int = 0
        package var cycle: [Int] = []
    }

    package enum Action: String, CaseIterable, Sendable {
        case scan
        case finish
        case check
        case place
        case advance
        case startCycle
        case enterPath
        case follow
        case copy
        // The compiler names the action that ends an algorithm.
        // swiftlint:disable:next identifier_name
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self,
              named: "DependencyOrder") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                rank: .value(SequenceMapping(length: config.count) { _ in 0 }),
                onPath: .value(SequenceMapping(length: config.count) { _ in 0 }))

            // One run of dependencies for each declaration, in declaration order; each run increases.
            Assume(
                config.count >= 0 && config.offsets.count == config.count + 1
                    && config.offsets[1] == 0 && config.offsets[config.count + 1] == config.targets.count
                    && IntRange(1, through: config.count).allSatisfy { number in
                        config.offsets[number] <= config.offsets[number + 1]
                            && IntRange(config.offsets[number] + 1, through: config.offsets[number + 1] - 1)
                                .allSatisfy { position in config.targets[position] < config.targets[position + 1] }
                    }
                    && IntRange(1, through: config.targets.count).allSatisfy { position in
                        config.targets[position] >= 1 && config.targets[position] <= config.count
                    }
            )

            Algorithm("DependencyOrder", fairness: .weak) {
                While(Action.scan, state.order.count < config.count) {
                    state.candidate.set(state.lowest)
                    Goto(Action.check)
                }
                Do(Action.finish) {
                    Stop()
                }
                Do(Action.check) {
                    If(state.candidate > config.count) {
                        Goto(Action.startCycle)
                    }.ElseIf(state.rank[state.candidate] == 0
                        && IntRange(config.offsets[state.candidate] + 1, through: config.offsets[state.candidate + 1])
                            .allSatisfy { position in state.rank[config.targets[position]] > 0 }) {
                        Goto(Action.place)
                    } else: {
                        state.candidate += 1
                        Goto(Action.check)
                    }
                }
                Do(Action.place) {
                    state.rank[state.candidate].set(state.order.count + 1)
                    state.order.append(state.candidate)
                    Goto(Action.advance)
                }
                Do(Action.advance) {
                    If(state.lowest <= config.count && state.rank[state.lowest] > 0) {
                        state.lowest += 1
                        Goto(Action.advance)
                    } else: {
                        Goto(Action.scan)
                    }
                }
                Do(Action.startCycle) {
                    state.candidate.set(state.lowest)
                    Goto(Action.enterPath)
                }
                Do(Action.enterPath) {
                    If(state.onPath[state.candidate] > 0) {
                        state.cursor.set(state.onPath[state.candidate])
                        Goto(Action.copy)
                    } else: {
                        state.onPath[state.candidate].set(state.path.count + 1)
                        state.path.append(state.candidate)
                        state.edge.set(config.offsets[state.candidate])
                        Goto(Action.follow)
                    }
                }
                Do(Action.follow) {
                    If(state.rank[config.targets[state.edge + 1]] > 0) {
                        state.edge += 1
                        Goto(Action.follow)
                    } else: {
                        state.candidate.set(config.targets[state.edge + 1])
                        Goto(Action.enterPath)
                    }
                }
                Do(Action.copy) {
                    If(state.cursor <= state.path.count) {
                        state.cycle.append(state.path[state.cursor])
                        state.cursor += 1
                        Goto(Action.copy)
                    } else: {
                        state.cycle.append(state.candidate)
                        Goto(Action.finish)
                    }
                }

                Invariant("cursorsStayInRange") {
                    state.rank.count == config.count && state.onPath.count == config.count
                        && state.lowest >= 1 && state.lowest <= config.count + 1
                        && state.candidate >= 0 && state.candidate <= config.count + 1
                        && state.order.count <= config.count
                        && state.path.count <= config.count && state.cycle.count <= config.count + 1
                }
                // Each placed declaration is in the order once, at its rank.
                Invariant("orderHoldsEachPlacedDeclarationOnce") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        state.rank[state.order[position]] == position
                    }
                    && IntRange(1, through: config.count).allSatisfy { number in
                        state.rank[number] >= 0 && state.rank[number] <= state.order.count
                    }
                }
                // Everything a declaration depends on comes before it.
                Invariant("everyDependencyComesFirst") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        IntRange(config.offsets[state.order[position]] + 1,
                                 through: config.offsets[state.order[position] + 1]).allSatisfy { edge in
                            state.rank[config.targets[edge]] > 0 && state.rank[config.targets[edge]] < position
                        }
                    }
                }
                // The tie-break: no earlier declaration was ready when a later one was placed.
                Invariant("eachPlacedDeclarationIsTheFirstReadyOne") {
                    IntRange(1, through: state.order.count).allSatisfy { position in
                        IntRange(1, through: state.order[position] - 1).allSatisfy { earlier in
                            (state.rank[earlier] > 0 && state.rank[earlier] < position)
                                || !IntRange(config.offsets[earlier] + 1, through: config.offsets[earlier + 1])
                                    .allSatisfy { edge in
                                        state.rank[config.targets[edge]] > 0 && state.rank[config.targets[edge]] < position
                                    }
                        }
                    }
                }
                // Every declaration before `lowest` is placed. `place` can place `lowest` itself; `advance`
                // then moves past it before the next `scan` reads it.
                Invariant("everyDeclarationBeforeLowestIsPlaced") {
                    IntRange(1, through: state.lowest - 1).allSatisfy { number in state.rank[number] > 0 }
                }
                // The walk starts at the first unplaced declaration and each next declaration is the first
                // unplaced dependency of the one before. It only starts when no declaration is ready.
                Invariant("pathFollowsTheFirstUnplacedDependency") {
                    state.path.count == 0 || (
                        state.path[1] == state.lowest
                            && IntRange(1, through: config.count).allSatisfy { number in
                                state.rank[number] > 0
                                    || !IntRange(config.offsets[number] + 1, through: config.offsets[number + 1])
                                        .allSatisfy { edge in state.rank[config.targets[edge]] > 0 }
                            }
                            && IntRange(1, through: state.path.count).allSatisfy { position in
                                state.rank[state.path[position]] == 0 && state.onPath[state.path[position]] == position
                            }
                            && IntRange(1, through: state.path.count - 1).allSatisfy { position in
                                IntRange(config.offsets[state.path[position]] + 1,
                                         through: config.offsets[state.path[position] + 1]).contains { edge in
                                    config.targets[edge] == state.path[position + 1]
                                        && IntRange(config.offsets[state.path[position]] + 1, through: edge - 1)
                                            .allSatisfy { before in state.rank[config.targets[before]] > 0 }
                                }
                            }
                    )
                }
                // A finished run placed every declaration, or found a cycle of unplaced declarations: it
                // starts and ends at the same one, and each next one is a dependency of the one before.
                Invariant("finishedRunHasAnOrderOrACycle") {
                    !Finished() || (state.cycle.count == 0 && state.order.count == config.count)
                        || (state.cycle.count >= 2 && state.order.count < config.count
                            && state.cycle[1] == state.cycle[state.cycle.count]
                            && IntRange(1, through: state.cycle.count).allSatisfy { position in
                                state.rank[state.cycle[position]] == 0
                            }
                            && IntRange(1, through: state.cycle.count - 1).allSatisfy { position in
                                IntRange(config.offsets[state.cycle[position]] + 1,
                                         through: config.offsets[state.cycle[position] + 1]).contains { edge in
                                    config.targets[edge] == state.cycle[position + 1]
                                }
                            })
                }
                Eventually("terminates", Finished())
            }
        }
    }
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
