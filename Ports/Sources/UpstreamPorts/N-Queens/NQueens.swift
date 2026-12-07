// The PlusCal search places queens on a board while avoiding attacks between them.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/N-Queens/QueensPluscal.tla

import SwiftTLA
import SwiftTLAMacros

/// The upstream N-Queens PlusCal algorithm with its published FourQueens scenario.
@TLAModel
package enum NQueensModel {
    package struct State {
        @TLAName("todo") package var pending: Set<[Int]> = Set<[Int]>([Array<Int>([])])
        @TLAName("sols") package var solutions: Set<[Int]> = Set<[Int]>()
    }

    package enum Action: String, CaseIterable, Sendable {
        case nextQueen = "nxtQ"
        case Terminating
    }

    package struct Configuration {
        @TLAName("N") package let boardSize: Int
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "QueensPluscal") { state, config in
            Extends(.naturals)
            Assume(config.boardSize > 0)

            Algorithm("Queens", fairness: .weak) {

                While(Action.nextQueen, !state.pending.expr.isEmpty) {
                    With(state.pending) { queens in
                        Let(queens.expr.count + 1) { nextQueen in
                            Let(
                                IntRange(1, through: config.boardSize).filter { column in
                                    !IntRange(1, through: queens.expr.count).contains { row in
                                        let placement = queens.expr.appending(column.expr)
                                        let priorColumn = placement[row]
                                        let newColumn = placement[nextQueen]
                                        let rowDifference = row.expr - nextQueen.expr
                                        return priorColumn == newColumn
                                            || priorColumn - newColumn == rowDifference
                                            || newColumn - priorColumn == rowDifference
                                    }
                                }
                            ) { columns in
                                Let(columns.expr.mapping { column in
                                    queens.expr.appending(column.expr)
                                }) { extensions in
                                    If(nextQueen.expr == config.boardSize) {
                                        state.pending.remove(queens)
                                        state.solutions.formUnion(extensions.expr)
                                    } else: {
                                        state.pending.set(state.pending.expr.removing(queens).union(extensions.expr))
                                    }
                                }
                            }
                        }
                    }
                }

                let validSolutions = Sequences(
                    of: IntRange(1, through: config.boardSize), lengths: IntRange(config.boardSize, through: config.boardSize)
                ).filter { placement in
                    IntRange(1, through: config.boardSize - 1).allSatisfy { row in
                        IntRange(row + 1, through: config.boardSize).allSatisfy { other in
                            let column = placement[row]
                            let otherColumn = placement[other]
                            let rowDifference = row - other
                            return column != otherColumn
                                && column - otherColumn != rowDifference
                                && otherColumn - column != rowDifference
                        }
                    }
                }
                Invariant("Invariant") {
                    state.solutions.expr.isSubset(of: validSolutions)
                        && (!state.pending.expr.isEmpty || validSolutions.isSubset(of: state.solutions.expr))
                }
                Invariant("NoSolutions") { state.solutions.expr.isEmpty }
                Eventually("Termination", Finished())

                Invariant("TypeInvariant") {
                    state.pending.allSatisfy { placement in
                        placement.count < config.boardSize && IntRange(1, through: placement.count).allSatisfy { row in
                            IntRange(1, through: config.boardSize).contains(placement[row])
                        }
                    }
                    state.solutions.allSatisfy { placement in
                        placement.count == config.boardSize && IntRange(1, through: placement.count).allSatisfy { row in
                            IntRange(1, through: config.boardSize).contains(placement[row])
                        }
                    }
                }
            }
        }
    }
}

package enum NQueensChecks {
    package typealias Run = NQueensModel.Machine.ValidationScenario

    package static let fourQueens = run("FourQueens", boardSize: 4)
    package static let oneQueen = run("OneQueen", boardSize: 1)

    private static func run(_ name: String, boardSize: Int) -> Run {
        .run(name,
             configuration: .init(boardSize: boardSize),
             checking: [.Invariant, .TypeInvariant, .Termination],
             expectingViolations: [.NoSolutions])
    }
}
