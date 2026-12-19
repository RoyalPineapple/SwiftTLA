// This configuration checks the interleaved actions of the multi-jug puzzle.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct DieHardestModel {
    @TLAName("Capacities") package let capacities: [[String: Int]]
    @TLAName("Goal") package let goal: Int
    static let copies = 1...2

    enum JugOperation: CaseIterable {
        case fill, empty, pour
    }

    private(set) package var c1: [String: Int]
    private(set) package var c2: [String: Int]
    private(set) package var s1: Int = 0
    private(set) package var s2: Int = 0

    init(capacities: [[String: Int]], goal: Int) {
        self.capacities = capacities
        self.goal = goal
        c1 = Dictionary(uniqueKeysWithValues: capacities[0].keys.map { j in (j, 0) })
        c2 = Dictionary(uniqueKeysWithValues: capacities[1].keys.map { j in (j, 0) })
    }

    /// Upstream `NextInterleaved`: pick a copy of the puzzle and one fill, empty or pour step on its jugs.
    @TLAName("NextInterleaved") @Action mutating func nextInterleaved() throws {
        let copy = try #oneOf(Self.copies)
        if copy == 1 {
            try moveFirstCopy()
            s1 += 1
        } else {
            try moveSecondCopy()
            s2 += 1
        }
    }

    private mutating func moveFirstCopy() throws {
        let capacityOf = capacities[0]
        let jug = try #oneOf(Set(capacityOf.keys))
        let operation = try #oneOf(JugOperation.allCases)
        switch operation {
        case .fill:
            c1[jug] = capacityOf[jug]!
        case .empty:
            c1[jug] = 0
        case .pour:
            let destination = try #oneOf(Set(capacityOf.keys))
            try #when(jug != destination)
            let space = capacityOf[destination]! - c1[destination]!
            if c1[jug]! < space {
                c1[destination]! += c1[jug]!
                c1[jug] = 0
            } else {
                c1[jug]! -= space
                c1[destination] = capacityOf[destination]!
            }
        }
    }

    private mutating func moveSecondCopy() throws {
        let capacityOf = capacities[1]
        let jug = try #oneOf(Set(capacityOf.keys))
        let operation = try #oneOf(JugOperation.allCases)
        switch operation {
        case .fill:
            c2[jug] = capacityOf[jug]!
        case .empty:
            c2[jug] = 0
        case .pour:
            let destination = try #oneOf(Set(capacityOf.keys))
            try #when(jug != destination)
            let space = capacityOf[destination]! - c2[destination]!
            if c2[jug]! < space {
                c2[destination]! += c2[jug]!
                c2[jug] = 0
            } else {
                c2[jug]! -= space
                c2[destination] = capacityOf[destination]!
            }
        }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool {
        !(c1.keys.contains { j in c1[j]! == goal } && c2.keys.contains { j in c2[j]! == goal })
    }
}

package enum DieHardestChecks {
    package typealias Run = DieHardestModel.Machine.ValidationScenario

    package static var mcDieHardest: Run {
        get throws {
            .run("MCDieHardest",
                     configuration: .init(capacities: [["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]], goal: 4),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }
}
