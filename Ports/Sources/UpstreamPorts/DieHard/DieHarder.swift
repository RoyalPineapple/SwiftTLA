// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "DieHarder")
package struct DieHarderModel {
    @TLAName("Jug") package let jugs: Set<String>
    @TLAName("Capacity") @TLADomain(keys: \Self.jugs, values: Int.all)
    package let capacities: [String: Int]
    @TLAName("Goal") package let goal: Int

    private(set) package var contents: [String: Int]

    init(jugs: Set<String>, capacities: [String: Int], goal: Int) {
        self.jugs = jugs
        self.capacities = capacities
        self.goal = goal
        contents = Dictionary(uniqueKeysWithValues: jugs.map { jug in (jug, 0) })
    }

    @Assumption var validCapacityAndGoal: Bool {
        Set(capacities.keys) == jugs && goal >= 0 && jugs.allSatisfy { jug in capacities[jug]! > 0 }
    }

    @TLAName("FillJug") @Action mutating func fillJug(@In(\Self.jugs) j: String) {
        contents[j] = capacities[j]!
    }

    @TLAName("EmptyJug") @Action mutating func emptyJug(@In(\Self.jugs) j: String) {
        contents[j] = 0
    }

    @TLAName("JugToJug") @Action mutating func jugToJug(@In(\Self.jugs) j: String, @In(\Self.jugs) k: String) throws {
        try require(j != k)
        if contents[j]! < capacities[k]! - contents[k]! {
            let amountPoured = contents[j]!
            contents[j] = 0
            contents[k] = contents[k]! + amountPoured
        } else {
            let amountPoured = capacities[k]! - contents[k]!
            contents[j] = contents[j]! - amountPoured
            contents[k] = capacities[k]!
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(contents.keys) == jugs && jugs.allSatisfy { jug in contents[jug]! >= 0 }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool { jugs.allSatisfy { jug in contents[jug]! != goal } }
}

package enum DieHarderChecks {
    package typealias Run = DieHarderModel.Machine.ValidationScenario

    package static var mcDieHarder: Run {
        get throws {
            try .run("MCDieHarder",
                     configuration: .init(jugs: ["j1", "j2"], capacities: ["j1": 3, "j2": 5], goal: 4),
                     checking: [.TypeOK],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var apDieHarder: Run {
        get throws {
            try .run("APDieHarder",
                     configuration: .init(jugs: ["small_OF_JUG", "big_OF_JUG"], capacities: ["small_OF_JUG": 3, "big_OF_JUG": 5], goal: 4),
                     checking: [.TypeOK])
        }
    }

    package static var threeJugs: Run {
        get throws {
            try .run("ThreeJugs", configuration: .init(jugs: ["cup", "flask", "pot"],
                     capacities: ["cup": 1, "flask": 2, "pot": 3], goal: 1), checking: [.TypeOK])
        }
    }
    package static var scenarios: [Run] { get throws { try [mcDieHarder, apDieHarder, threeJugs] } }
}
