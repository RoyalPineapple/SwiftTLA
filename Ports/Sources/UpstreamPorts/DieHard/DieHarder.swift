// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DieHarder") @TLAModel
package struct DieHarderModel {
    @TLAName("Jug") package let jugs: Set<String>
    @TLAName("Capacity")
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
        try #when(j != k)
        if contents[j]! < capacities[k]! - contents[k]! {
            let amountPoured = contents[j]!
            contents[j] = 0
            contents[k]! += amountPoured
        } else {
            let amountPoured = capacities[k]! - contents[k]!
            contents[j]! -= amountPoured
            contents[k] = capacities[k]!
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(contents.keys) == jugs && jugs.allSatisfy { jug in contents[jug]! >= 0 }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool { jugs.allSatisfy { jug in contents[jug]! != goal } }
}
