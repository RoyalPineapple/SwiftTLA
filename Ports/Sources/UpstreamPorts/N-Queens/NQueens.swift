// The PlusCal search places queens on a board while avoiding attacks between them.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/N-Queens/QueensPluscal.tla

import SwiftTLA
import SwiftTLAMacros

/// The upstream N-Queens PlusCal algorithm with its published FourQueens scenario.
@TLAModel(named: "QueensPluscal")
package struct NQueensModel {
    @TLAName("N") package let boardSize: Int
    @TLAName("todo") package var pending: Set<[Int]> = [[]]
    @TLAName("sols") package var solutions: Set<[Int]> = []

    var columns: ClosedRange<Int> { 1...boardSize }
    var completeSolutions: Set<[Int]> {
        Array.all(of: columns, counts: [boardSize]).filter { placement in
            (0..<(boardSize - 1)).allSatisfy { row in
                ((row + 1)..<boardSize).allSatisfy { other in
                    placement[row] != placement[other]
                        && placement[row] - placement[other] != row - other
                        && placement[other] - placement[row] != row - other
                }
            }
        }
    }

    @Assumption var positiveBoardSize: Bool { boardSize > 0 }

    @Process("QueensPluscal")
    mutating func placeQueens() async throws {
        try await nextQueen()
    }

    @TLAName("nxtQ")
    mutating func nextQueen() throws -> Progress<Void> {
        if pending.isEmpty {
            return .completed()
        } else {
            let queens = try oneOf(pending)
            let nextRow = queens.count
            let freeColumns = Set(columns.filter { column in
                !(0..<nextRow).contains { row in
                    queens[row] == column || queens[row] - column == row - nextRow
                        || column - queens[row] == row - nextRow
                }
            })
            let extensions = Set(freeColumns.map { column in queens + [column] })
            if nextRow + 1 == boardSize {
                pending.remove(queens)
                solutions.formUnion(extensions)
            } else {
                pending = pending.subtracting(Set([queens])).union(extensions)
            }
            return .pending
        }
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next) }

    @Invariant("TypeInvariant") var typeInvariant: Bool {
        pending.allSatisfy { placement in
            placement.count < boardSize && Array.all(of: columns).contains(placement)
        } && solutions.allSatisfy { placement in
            placement.count == boardSize && Array.all(of: columns).contains(placement)
        }
    }

    @Invariant("Invariant") var correctSolutions: Bool {
        solutions.isSubset(of: completeSolutions) && (!pending.isEmpty || completeSolutions.isSubset(of: solutions))
    }

    @Invariant("NoSolutions") var noSolutions: Bool { solutions.isEmpty }
    @Temporal("Termination") var termination: TemporalProperty { .eventually(isFinished) }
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
