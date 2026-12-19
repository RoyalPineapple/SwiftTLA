// The board advances one generation according to each cell’s live neighbors.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/GameOfLife/GameOfLife.tla

import SwiftTLA
import SwiftTLAMacros

// Upstream: specifications/GameOfLife/GameOfLife.tla
@TLAName("GameOfLife") @TLAModel
package struct GameOfLifeModel {
    package struct Position: Hashable, Sendable {
        package let column: Int
        package let row: Int
    }

    @TLAName("N") package let gridSize: Int
    private(set) package var grid: TotalMap<Position, Bool>

    var positions: Set<Position> { Self.boardPositions(gridSize) }

    init(gridSize: Int) {
        self.gridSize = gridSize
        grid = #anyOf(TotalMap.all(from: Self.boardPositions(gridSize), to: [false, true]))
    }

    static func boardPositions(_ size: Int) -> Set<Position> {
        Set((1...size).flatMap { column in
            (1...size).map { row in Position(column: column, row: row) }
        })
    }

    @Assumption var naturalGridSize: Bool { gridSize >= 0 }

    @TLAName("Next") @Action mutating func advanceGeneration() {
        grid = TotalMap(keys: positions) { cell in Self.aliveInNextGeneration(cell, positions, grid) }
    }

    static func aliveInNextGeneration(_ cell: Position, _ positions: Set<Position>, _ grid: TotalMap<Position, Bool>) -> Bool {
        let liveNeighborCount = positions.filter { neighbor in
            ((cell.column - 1)...(cell.column + 1)).contains(neighbor.column)
                && ((cell.row - 1)...(cell.row + 1)).contains(neighbor.row)
                && neighbor != cell && grid[neighbor]
        }.count
        return liveNeighborCount == 3 || (grid[cell] && liveNeighborCount == 2)
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(grid.keys) == positions
    }
}

package enum GameOfLifeChecks {
    package typealias Run = GameOfLifeModel.Machine.ValidationScenario

    package static let gameOfLife: Run = .run("GameOfLife", configuration: .init(gridSize: 4), checking: [.TypeOK])
}
