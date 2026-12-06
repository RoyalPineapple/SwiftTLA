// The direct TLA+ model searches for placements of queens that do not attack one another.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/N-Queens/Queens.tla

import SwiftTLA
import SwiftTLAMacros

/// The upstream direct-TLA Queens model with its published FourQueens scenario.
@TLAModel
package enum QueensModel {
    package struct State {
        @TLAName("todo") package var pending: Set<[Int]> = Set<[Int]>([Array<Int>([])])
        @TLAName("sols") package var solutions: Set<[Int]> = Set<[Int]>()
    }

    package enum Action: String, CaseIterable, Sendable { case placeQueen = "PlaceQueen" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Queens") { state, scope in
            Extends(.naturals, .sequences)
            let N = scope.parameter(as: Int.self, in: 1...4)
            Assume(N > 0)

            Do(Action.placeQueen) {
                With(state.pending) { queens in
                    let nextQueen = queens.count + 1
                    let columns = IntRange(1, through: N).filter { column in
                        !IntRange(1, through: queens.count).contains { row in
                            queens.appending(column).at(row.expr) == queens.appending(column).at(nextQueen)
                                || queens.appending(column).at(row.expr) - queens.appending(column).at(nextQueen)
                                    == row.expr - nextQueen
                                || queens.appending(column).at(nextQueen) - queens.appending(column).at(row.expr)
                                    == row.expr - nextQueen
                        }
                    }
                    let extensions = columns.mapping { column in queens.appending(column) }
                    If(nextQueen == N) {
                        state.pending.remove(queens)
                        state.solutions.formUnion(extensions)
                    } else: {
                        state.pending.set(state.pending.removing(queens).union(extensions))
                    }
                }
            }
            WeakFairnessNext()

            let solutions = Sequences(of: IntRange(1, through: N), lengths: IntRange(N, through: N))
                .filter { placement in
                    IntRange(1, through: N - 1).allSatisfy { row in
                        IntRange(row + 1, through: N).allSatisfy { other in
                            let column = placement[row]
                            let otherColumn = placement[other]
                            let rowDifference = row - other
                            return column != otherColumn
                                && column - otherColumn != rowDifference
                                && otherColumn - column != rowDifference
                        }
                    }
                }
            Invariant("TypeInvariant") {
                state.pending.allSatisfy { placement in
                    placement.count < N && IntRange(1, through: placement.count).allSatisfy { row in
                        IntRange(1, through: N).contains(placement[row])
                    }
                }
                state.solutions.allSatisfy { placement in
                    placement.count == N && IntRange(1, through: placement.count).allSatisfy { row in
                        IntRange(1, through: N).contains(placement[row])
                    }
                }
            }
            Invariant("Invariant") {
                state.solutions.isSubset(of: solutions)
                !state.pending.isEmpty || solutions.isSubset(of: state.solutions)
            }
            Invariant("NoSolutions") { state.solutions.isEmpty }
            Eventually("Termination", state.pending.isEmpty)
        }
    }
}

package enum QueensChecks {
    package typealias Run = QueensModel.Machine.ValidationScenario

    package static var fourQueens: Run {
        get throws {
            try .run("FourQueens",
                     configuration: .init(N: 4),
                     checking: [.TypeInvariant, .Invariant],
                     expectingViolations: [.NoSolutions],
                     deadlock: nil)
        }
    }
}
