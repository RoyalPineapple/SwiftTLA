// This configuration checks the interleaved actions of the multi-jug puzzle.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package struct DieHardestModel {
    @TLAName("Capacities") @TLADomain(Set<[[String: Int]]>([[["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]]])) package let capacities: [[String: Int]]
    @TLAName("Goal") package let goal: Int
    static let copies = 1...2
    /// 0 fills a jug, 1 empties it, 2 pours it into another.
    static let operations = 0...2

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
        let copy = try oneOf(Self.copies)
        let operation = try oneOf(Self.operations)
        if copy == 1 {
            let j = try oneOf(Set(capacities[0].keys))
            if operation == 0 {
                c1[j] = capacities[0][j]!
            } else if operation == 1 {
                c1[j] = 0
            } else {
                let k = try oneOf(Set(capacities[0].keys))
                try require(j != k)
                if c1[j]! < capacities[0][k]! - c1[k]! {
                    let amount = c1[j]!
                    c1[j] = 0
                    c1[k] = c1[k]! + amount
                } else {
                    let amount = capacities[0][k]! - c1[k]!
                    c1[j] = c1[j]! - amount
                    c1[k] = capacities[0][k]!
                }
            }
            s1 = s1 + 1
        } else {
            let j = try oneOf(Set(capacities[1].keys))
            if operation == 0 {
                c2[j] = capacities[1][j]!
            } else if operation == 1 {
                c2[j] = 0
            } else {
                let k = try oneOf(Set(capacities[1].keys))
                try require(j != k)
                if c2[j]! < capacities[1][k]! - c2[k]! {
                    let amount = c2[j]!
                    c2[j] = 0
                    c2[k] = c2[k]! + amount
                } else {
                    let amount = capacities[1][k]! - c2[k]!
                    c2[j] = c2[j]! - amount
                    c2[k] = capacities[1][k]!
                }
            }
            s2 = s2 + 1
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
            try .run("MCDieHardest",
                     configuration: .init(capacities: [["j1": 5, "j2": 3], ["j1": 5, "j2": 3, "j3": 3]], goal: 4),
                     checking: [],
                     expectingViolations: [.NotSolved],
                     checkingMode: .decisiveCounterexample)
        }
    }
}
