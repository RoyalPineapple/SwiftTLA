// The puzzle asks which stone weights can measure every whole weight up to a given total.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/CarTalkPuzzle/CarTalkPuzzle.toolbox/Model_2/CarTalkPuzzle.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "CarTalkPuzzle")
package struct CarTalkPuzzleModel {
    @TLAName("N") package let totalWeight: Int
    @TLAName("P") package let pieceCount: Int
    package let findSolutions: Bool

    static func Sum(_ pieces: [Int: Int], _ indices: Set<Int>) -> Int {
        func sum(_ remaining: Set<Int>) -> Int {
            guard !remaining.isEmpty else { return 0 }
            let index = remaining.first(where: { _ in true })!
            return pieces[index]! + sum(remaining.subtracting(Set([index])))
        }
        return sum(indices)
    }

    static func isSorted(_ pieces: [Int: Int], _ pieceCount: Int) -> Bool {
        (1...pieceCount).allSatisfy { i in
            ((i + 1)...pieceCount).allSatisfy { j in pieces[i]! <= pieces[j]! }
        }
    }

    static func weighsEveryAmount(_ pieces: [Int: Int], _ totalWeight: Int, _ pieceCount: Int) -> Bool {
        let pans = Set.all(subsetsOf: 1...pieceCount)
        return (1...totalWeight).allSatisfy { weight in
            pans.contains { left in
                pans.contains { right in
                    left.intersection(right).isEmpty && weight + Sum(pieces, left) == Sum(pieces, right)
                }
            }
        }
    }

    static func allSolutions(_ totalWeight: Int, _ pieceCount: Int) -> Set<[Int]> {
        let indices = 1...pieceCount
        let breaks = Dictionary.all(from: indices, to: 1...totalWeight).filter { pieces in
            Sum(pieces, Set(indices)) == totalWeight && isSorted(pieces, pieceCount)
        }
        return Set(breaks.filter { pieces in
            weighsEveryAmount(pieces, totalWeight, pieceCount)
        }.map { pieces in (1...pieceCount).map { index in pieces[index]! } })
    }

    @Assumption var printedSolution: Bool {
        let marker = "$!@$!@$!@$!@$!"
        let threeToTheFourth = 3 * 3 * 3 * 3
        return findSolutions ? printValue(Pair(first: marker, second: Self.allSolutions(totalWeight, pieceCount)))
            : printValue(Pair(first: marker, second: Pair(first: threeToTheFourth * 3 - 1, second: 40 + threeToTheFourth)))
    }
}

package enum CarTalkPuzzleChecks {
    package typealias Run = CarTalkPuzzleModel.ValidationScenario

    package static let arithmetic: Run = .init(name: "Arithmetic", configuration: .init(totalWeight: 40, pieceCount: 4, findSolutions: false))

    package static let allSolutions: Run = .init(name: "AllSolutions", configuration: .init(totalWeight: 15, pieceCount: 4, findSolutions: true))

    package static let fivePieceSolutions: Run = .init(name: "FivePieceSolutions", configuration: .init(totalWeight: 121, pieceCount: 5, findSolutions: true))
}
