// Move one disk at a time until every disk is on the last tower.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/tower_of_hanoi/Hanoi.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("Hanoi") @TLAModel
package struct TowerOfHanoiModel {
    @TLAName("D") package let diskCount: Int
    @TLAName("N") package let pegCount: Int
    private(set) package var towers: [Int]

    var pegs: ClosedRange<Int> { 1...pegCount }
    var diskRanks: ClosedRange<Int> { 1...diskCount }
    var diskBits: [Int] { Self.bits(diskCount) }
    var allDisksMask: Int { Self.mask(diskCount) }

    init(diskCount: Int, pegCount: Int) {
        self.diskCount = diskCount
        self.pegCount = pegCount
        towers = (1...pegCount).map { peg in peg == 1 ? Self.mask(diskCount) : 0 }
    }

    static func bits(_ count: Int) -> [Int] {
        (1...count).map { rank in
            Array(repeating: 2, count: rank - 1).foldRight(1) { factor, total in factor * total }
        }
    }

    static func mask(_ count: Int) -> Int {
        bits(count).foldRight(0) { diskBit, total in diskBit + total }
    }

    @TLAName("Next") @Action mutating func moveTopDisk() throws {
        let rank = try #oneOf(diskRanks)
        let sourcePeg = try #oneOf(pegs)
        let destinationPeg = try #oneOf(pegs)
        let diskBit = diskBits[rank - 1]
        try #when(sourcePeg != destinationPeg)
        // Both pegs must have every smaller bit clear, and the source must contain the moving disk.
        try #when(towers[sourcePeg - 1] % (2 * diskBit) == diskBit && towers[destinationPeg - 1] % diskBit == 0)
        towers[sourcePeg - 1] -= diskBit
        towers[destinationPeg - 1] += diskBit
    }

    @TLAName("Inv") @Invariant var conservedDisks: Bool {
        towers.foldRight(0) { tower, total in tower + total } == allDisksMask
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        towers.allSatisfy { tower in tower >= 0 && tower <= allDisksMask }
    }

    // A counterexample gives the sequence of moves that assembles the last tower.
    @TLAName("NotSolved") @Invariant var notSolved: Bool { towers[pegCount - 1] != allDisksMask }
}
