// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("DieHarder") @TLAModel
package struct DieHarderModel {
    /// The jugs of the published configurations and the port's three-jug check, spelled as upstream's strings.
    package enum Jug: String, CaseIterable, Sendable {
        case j1, j2, cup, flask, pot
        case small = "small_OF_JUG", big = "big_OF_JUG"
    }

    @TLAName("Jug") package let jugs: Set<Jug>
    @TLAName("Capacity")
    package let capacities: TotalMap<Jug, Int>
    @TLAName("Goal") package let goal: Int

    private(set) package var contents: TotalMap<Jug, Int>

    package init(jugs: Set<Jug>, capacities: TotalMap<Jug, Int>, goal: Int) {
        self.jugs = jugs
        self.capacities = capacities
        self.goal = goal
        contents = TotalMap(keys: jugs, repeating: 0)
    }

    @Assumption var validCapacityAndGoal: Bool {
        Set(capacities.keys) == jugs && goal >= 0 && jugs.allSatisfy { jug in capacities[jug] > 0 }
    }

    @TLAName("FillJug") @Action mutating func fillJug(@In(\Self.jugs) j: Jug) {
        contents[j] = capacities[j]
    }

    @TLAName("EmptyJug") @Action mutating func emptyJug(@In(\Self.jugs) j: Jug) {
        contents[j] = 0
    }

    @TLAName("JugToJug") @Action mutating func jugToJug(@In(\Self.jugs) j: Jug, @In(\Self.jugs) k: Jug) throws {
        try #when(j != k)
        if contents[j] < capacities[k] - contents[k] {
            let amountPoured = contents[j]
            contents[j] = 0
            contents[k] += amountPoured
        } else {
            let amountPoured = capacities[k] - contents[k]
            contents[j] -= amountPoured
            contents[k] = capacities[k]
        }
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(contents.keys) == jugs && jugs.allSatisfy { jug in contents[jug] >= 0 }
    }

    @TLAName("NotSolved") @Invariant var notSolved: Bool { jugs.allSatisfy { jug in contents[jug] != goal } }
}
