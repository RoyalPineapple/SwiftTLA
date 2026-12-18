// These configurations compare parallel jug moves with the variant that freezes moves.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "DieHardestParallel")
package struct DieHardestParallelModel {
    @TLAName("Capacities") @TLADomain(Set<[[String: Int]]>([[["j1": 9, "j2": 10], ["j1": 1, "j2": 3]]]))
    package let capacities: [[String: Int]]
    @TLAName("Goal") package let goal: Int
    @TLAName("Freeze") package let freeze: Bool

    private(set) package var c1: [String: Int]
    private(set) package var c2: [String: Int]
    private(set) package var s1: Int = 0
    private(set) package var s2: Int = 0

    var firstCapacities: [String: Int] { capacities[0] }
    var secondCapacities: [String: Int] { capacities[1] }

    init(capacities: [[String: Int]], goal: Int, freeze: Bool) {
        self.capacities = capacities
        self.goal = goal
        self.freeze = freeze
        c1 = Dictionary(uniqueKeysWithValues: Set(capacities[0].keys).map { jug in (jug, 0) })
        c2 = Dictionary(uniqueKeysWithValues: Set(capacities[1].keys).map { jug in (jug, 0) })
    }

    @TLAName("NextParallel") @Action mutating func nextParallel() throws {
        try require(!freeze)
        let c1Jug = try oneOf(Set(firstCapacities.keys))
        let c1Operation = try oneOf([0, 1, 2])
        if c1Operation == 0 {
            c1[c1Jug] = firstCapacities[c1Jug]!
        } else if c1Operation == 1 {
            c1[c1Jug] = 0
        } else {
            let destination = try oneOf(Set(firstCapacities.keys))
            try require(c1Jug != destination)
            let space = firstCapacities[destination]! - c1[destination]!
            if c1[c1Jug]! < space {
                let amount = c1[c1Jug]!
                c1[c1Jug] = 0
                c1[destination] = c1[destination]! + amount
            } else {
                c1[c1Jug] = c1[c1Jug]! - space
                c1[destination] = firstCapacities[destination]!
            }
        }

        let c2Jug = try oneOf(Set(secondCapacities.keys))
        let c2Operation = try oneOf([0, 1, 2])
        if c2Operation == 0 {
            c2[c2Jug] = secondCapacities[c2Jug]!
        } else if c2Operation == 1 {
            c2[c2Jug] = 0
        } else {
            let destination = try oneOf(Set(secondCapacities.keys))
            try require(c2Jug != destination)
            let space = secondCapacities[destination]! - c2[destination]!
            if c2[c2Jug]! < space {
                let amount = c2[c2Jug]!
                c2[c2Jug] = 0
                c2[destination] = c2[destination]! + amount
            } else {
                c2[c2Jug] = c2[c2Jug]! - space
                c2[destination] = secondCapacities[destination]!
            }
        }
    }

    @TLAName("NextParallelFreeze") @Action mutating func nextParallelFreeze() throws {
        try require(freeze)
        if !c1.values.contains(goal) {
            let c1Jug = try oneOf(Set(firstCapacities.keys))
            let c1Operation = try oneOf([0, 1, 2])
            if c1Operation == 0 {
                c1[c1Jug] = firstCapacities[c1Jug]!
            } else if c1Operation == 1 {
                c1[c1Jug] = 0
            } else {
                let destination = try oneOf(Set(firstCapacities.keys))
                try require(c1Jug != destination)
                let space = firstCapacities[destination]! - c1[destination]!
                if c1[c1Jug]! < space {
                    let amount = c1[c1Jug]!
                    c1[c1Jug] = 0
                    c1[destination] = c1[destination]! + amount
                } else {
                    c1[c1Jug] = c1[c1Jug]! - space
                    c1[destination] = firstCapacities[destination]!
                }
            }
        }
        if !c2.values.contains(goal) {
            let c2Jug = try oneOf(Set(secondCapacities.keys))
            let c2Operation = try oneOf([0, 1, 2])
            if c2Operation == 0 {
                c2[c2Jug] = secondCapacities[c2Jug]!
            } else if c2Operation == 1 {
                c2[c2Jug] = 0
            } else {
                let destination = try oneOf(Set(secondCapacities.keys))
                try require(c2Jug != destination)
                let space = secondCapacities[destination]! - c2[destination]!
                if c2[c2Jug]! < space {
                    let amount = c2[c2Jug]!
                    c2[c2Jug] = 0
                    c2[destination] = c2[destination]! + amount
                } else {
                    c2[c2Jug] = c2[c2Jug]! - space
                    c2[destination] = secondCapacities[destination]!
                }
            }
        }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool {
        !(c1.values.contains(goal) && c2.values.contains(goal))
    }
}

package enum DieHardestParallelChecks {
    package typealias Run = DieHardestParallelModel.Machine.ValidationScenario

    package static var nextParallel: Run {
        get throws {
            try .run("NextParallel",
                     configuration: .init(capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], goal: 2, freeze: false),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var nextParallelFreeze: Run {
        get throws {
            try .run("NextParallelFreeze",
                     configuration: .init(capacities: [["j1": 9, "j2": 10], ["j1": 1, "j2": 3]], goal: 2, freeze: true),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    /// The published global search holds a component fixed on every branch
    /// after its first solution. Filling a full jug or emptying an empty one
    /// already permits that move in every reachable component of this puzzle.
    package static var nextParallelGlobalFreeze: Run {
        get throws {
            let ordinary = try nextParallel
            return try .run("NextParallelGlobalFreeze",
                            configuration: ordinary.configuration,
                            checking: [],
                            expectingViolations: [.NotSolved],
                            checkingMode: .decisiveCounterexample,
                            freezing: .init([\.c1, \.c2], whenContaining: ordinary.configuration.goal))
        }
    }

    package static var scenarios: [Run] { get throws { try [nextParallel, nextParallelFreeze] } }
}
