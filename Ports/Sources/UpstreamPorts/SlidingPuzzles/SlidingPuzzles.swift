// Slide one piece one square at a time until the large square reaches the exit.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlidingPuzzles/SlidingPuzzles.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("SlidingPuzzles") @TLAModel
package struct SlidingPuzzlesModel {
    /// A board square: column `x` from the left, row `y` from the top.
    package struct Position: Hashable, Sendable {
        package let x: Int
        package let y: Int
    }
    package typealias Piece = Set<Position>

    // Starting board, top row first. Each letter is one piece. Dots are empty.
    // A B B C
    // A B B C
    // D E E F
    // D G H F
    // I . . J
    private(set) package var board: Set<Piece> = Set<Piece>([
        [Position(x: 0, y: 0), Position(x: 0, y: 1)],
        [Position(x: 1, y: 0), Position(x: 2, y: 0), Position(x: 1, y: 1), Position(x: 2, y: 1)],
        [Position(x: 3, y: 0), Position(x: 3, y: 1)],
        [Position(x: 0, y: 2), Position(x: 0, y: 3)],
        [Position(x: 1, y: 2), Position(x: 2, y: 2)],
        [Position(x: 3, y: 2), Position(x: 3, y: 3)],
        [Position(x: 1, y: 3)],
        [Position(x: 2, y: 3)],
        [Position(x: 0, y: 4)],
        [Position(x: 3, y: 4)]
    ])

    var positions: Set<Position> {
        Set((0...3).flatMap { x in (0...4).map { y in Position(x: x, y: y) } })
    }

    static let directions = Set<Position>([
        Position(x: 1, y: 0), Position(x: 0, y: 1),
        Position(x: -1, y: 0), Position(x: 0, y: -1)
    ])

    @TLAName("Next") @Action mutating func slidePieceOneCell() throws {
        let empty = positions.subtracting(Set(board.flatMap { $0 }))
        let emptySquare = try #oneOf(empty)
        let offsetToPiece = try #oneOf(Self.directions)
        let occupiedSquare = Position(x: emptySquare.x + offsetToPiece.x, y: emptySquare.y + offsetToPiece.y)
        try #when(positions.contains(occupiedSquare) && !empty.contains(occupiedSquare))
        let piece = #choose(from: board) { candidate in
            candidate.contains(occupiedSquare) && board.allSatisfy { other in
                !other.contains(occupiedSquare) || other == candidate
            }
        }
        let movedPiece = Set(piece.map { point in
            Position(x: point.x - offsetToPiece.x, y: point.y - offsetToPiece.y)
        })
        let others = board.subtracting([piece])
        try #when(movedPiece.isSubset(of: positions) && others.allSatisfy { other in movedPiece.intersection(other).isEmpty })
        board = others.union([movedPiece])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        board.allSatisfy { piece in piece.isSubset(of: positions) }
    }

    @TLAName("KlotskiGoal") @Invariant var klotskiGoal: Bool {
        let exit = positions.filter { square in (1...2).contains(square.x) && square.y >= 3 }
        return !board.contains(exit)
    }
}

package enum SlidingPuzzlesChecks {
    package typealias Run = SlidingPuzzlesModel.Machine.ValidationScenario

    package static let upstream = Run.run("Upstream",
        checking: [.TypeOK],
        expectingViolations: [.KlotskiGoal],
        behavior: .initialAndNext)

    package static let scenarios = [upstream]
}
