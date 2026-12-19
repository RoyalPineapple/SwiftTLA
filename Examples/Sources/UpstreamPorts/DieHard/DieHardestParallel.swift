// These configurations compare parallel jug moves with the variant that freezes moves.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHardest.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DieHardestParallel") @TLAModel
package struct DieHardestParallelModel {
    @TLAName("Capacities")
    package let capacities: [TotalMap<String, Int>]
    @TLAName("Goal") package let goal: Int
    @TLAName("Freeze") package let freeze: Bool

    enum JugOperation: CaseIterable {
        case fill, empty, pour
    }

    private(set) package var c1: TotalMap<String, Int>
    private(set) package var c2: TotalMap<String, Int>
    private(set) package var s1: Int = 0
    private(set) package var s2: Int = 0

    var firstCapacities: TotalMap<String, Int> { capacities[0] }
    var secondCapacities: TotalMap<String, Int> { capacities[1] }

    init(capacities: [TotalMap<String, Int>], goal: Int, freeze: Bool) {
        self.capacities = capacities
        self.goal = goal
        self.freeze = freeze
        c1 = TotalMap(keys: capacities[0].keys, repeating: 0)
        c2 = TotalMap(keys: capacities[1].keys, repeating: 0)
    }

    @TLAName("NextParallel") @Action mutating func nextParallel() throws {
        try #when(!freeze)
        try moveFirstCopy()
        try moveSecondCopy()
    }

    @TLAName("NextParallelFreeze") @Action mutating func nextParallelFreeze() throws {
        try #when(freeze)
        if !c1.values.contains(goal) {
            try moveFirstCopy()
        }
        if !c2.values.contains(goal) {
            try moveSecondCopy()
        }
    }

    private mutating func moveFirstCopy() throws {
        let jug = try #oneOf(Set(firstCapacities.keys))
        let operation = try #oneOf(JugOperation.allCases)
        switch operation {
        case .fill:
            c1[jug] = firstCapacities[jug]
        case .empty:
            c1[jug] = 0
        case .pour:
            let destination = try #oneOf(Set(firstCapacities.keys))
            try #when(jug != destination)
            let space = firstCapacities[destination] - c1[destination]
            if c1[jug] < space {
                c1[destination] += c1[jug]
                c1[jug] = 0
            } else {
                c1[jug] -= space
                c1[destination] = firstCapacities[destination]
            }
        }
    }

    private mutating func moveSecondCopy() throws {
        let jug = try #oneOf(Set(secondCapacities.keys))
        let operation = try #oneOf(JugOperation.allCases)
        switch operation {
        case .fill:
            c2[jug] = secondCapacities[jug]
        case .empty:
            c2[jug] = 0
        case .pour:
            let destination = try #oneOf(Set(secondCapacities.keys))
            try #when(jug != destination)
            let space = secondCapacities[destination] - c2[destination]
            if c2[jug] < space {
                c2[destination] += c2[jug]
                c2[jug] = 0
            } else {
                c2[jug] -= space
                c2[destination] = secondCapacities[destination]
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
            .run("NextParallel",
                     configuration: .init(capacities: [TotalMap(["j1": 9, "j2": 10]), TotalMap(["j1": 1, "j2": 3])], goal: 2, freeze: false),
                     checking: [],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var nextParallelFreeze: Run {
        get throws {
            .run("NextParallelFreeze",
                     configuration: .init(capacities: [TotalMap(["j1": 9, "j2": 10]), TotalMap(["j1": 1, "j2": 3])], goal: 2, freeze: true),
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
