// Slide one piece one square at a time until the large square reaches the exit.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/SlidingPuzzles/SlidingPuzzles.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("SlidingPuzzles") @TLAModel
package struct SlidingPuzzlesModel {
    package typealias Position = Pair<Int, Int>
    package typealias Piece = Set<Position>

    // Starting board, top row first. Each letter is one piece. Dots are empty.
    // A B B C
    // A B B C
    // D E E F
    // D G H F
    // I . . J
    private(set) package var board: Set<Piece> = Set<Piece>([
        [Pair(first: 0, second: 0), Pair(first: 0, second: 1)],
        [Pair(first: 1, second: 0), Pair(first: 2, second: 0), Pair(first: 1, second: 1), Pair(first: 2, second: 1)],
        [Pair(first: 3, second: 0), Pair(first: 3, second: 1)],
        [Pair(first: 0, second: 2), Pair(first: 0, second: 3)],
        [Pair(first: 1, second: 2), Pair(first: 2, second: 2)],
        [Pair(first: 3, second: 2), Pair(first: 3, second: 3)],
        [Pair(first: 1, second: 3)],
        [Pair(first: 2, second: 3)],
        [Pair(first: 0, second: 4)],
        [Pair(first: 3, second: 4)]
    ])

    var positions: Set<Position> {
        Set((0...3).flatMap { x in (0...4).map { y in Pair(first: x, second: y) } })
    }

    static let directions = Set<Position>([
        Pair(first: 1, second: 0), Pair(first: 0, second: 1),
        Pair(first: -1, second: 0), Pair(first: 0, second: -1)
    ])

    @TLAName("Next") @Action mutating func slidePieceOneCell() throws {
        let empty = positions.subtracting(Set(board.flatMap { $0 }))
        let emptySquare = try #oneOf(empty)
        let offsetToPiece = try #oneOf(Self.directions)
        let occupiedSquare = Pair(
            first: emptySquare.first + offsetToPiece.first,
            second: emptySquare.second + offsetToPiece.second
        )
        try #when(positions.contains(occupiedSquare) && !empty.contains(occupiedSquare))
        let piece = #choose(from: board) { candidate in
            candidate.contains(occupiedSquare) && board.allSatisfy { other in
                !other.contains(occupiedSquare) || other == candidate
            }
        }
        let movedPiece = Set(piece.map { point in
            Pair(first: point.first - offsetToPiece.first, second: point.second - offsetToPiece.second)
        })
        let others = board.subtracting(Set([piece]))
        try #when(movedPiece.isSubset(of: positions) && others.allSatisfy { other in movedPiece.intersection(other).isEmpty })
        board = others.union([movedPiece])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        board.allSatisfy { piece in piece.isSubset(of: positions) }
    }

    @TLAName("KlotskiGoal") @Invariant var klotskiGoal: Bool {
        let exit = positions.filter { square in (1...2).contains(square.first) && square.second >= 3 }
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
