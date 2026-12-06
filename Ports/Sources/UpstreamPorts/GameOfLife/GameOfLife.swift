// The board advances one generation according to each cell’s live neighbors.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/GameOfLife/GameOfLife.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/GameOfLife/GameOfLife.tla
@TLAModel
package enum GameOfLifeModel {
    package typealias Position = Pair<Int, Int>
    package struct Configuration: Sendable {
        @TLAName("N") package let gridSize: Int
    }

    package struct State {
        package var grid: [Position: Bool]
    }

    package enum Action: String, CaseIterable, Sendable { case advanceGeneration = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "GameOfLife") { (scope: SpecificationScope, config: Configuration.Fields) in
            Assume(config.gridSize >= 0)

            let positions = IntRange(1, through: config.gridSize).flatMapping { column in
                IntRange(1, through: config.gridSize).mapping { row in
                    Pair<Int, Int>.literal(column.expr, row.expr)
                }
            }
            let grids = Functions(from: positions, to: Bool.all)

            let state = State.initially(in: scope, grid: .oneOf(grids))

            Do(Action.advanceGeneration) {
                state.grid.set(
                    Dictionary<Position, Bool>.mapping(over: positions) { cell in
                        let liveNeighborCount = positions.filter { neighbor in
                            IntRange(cell.expr.first() - 1, through: cell.expr.first() + 1)
                                .contains(neighbor.expr.first())
                                && IntRange(cell.expr.second() - 1, through: cell.expr.second() + 1)
                                    .contains(neighbor.expr.second())
                                && (neighbor.expr.first() != cell.expr.first()
                                    || neighbor.expr.second() != cell.expr.second())
                                && state.grid[neighbor.expr]
                        }.count
                        return liveNeighborCount == 3 || (state.grid[cell.expr] && liveNeighborCount == 2)
                    }
                )
            }

            Invariant("TypeOK") { grids.contains(state.grid) }
        }
    }
}

package enum GameOfLifeChecks {
    package typealias Run = GameOfLifeModel.Machine.ValidationScenario

    package static var gameOfLife: Run {
        get throws { try .run("GameOfLife", configuration: .init(gridSize: 4), checking: [.TypeOK]) }
    }
}
