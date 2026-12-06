// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHarderModel {
    package enum Step: String, CaseIterable {
        case fillJug = "FillJug"
        case emptyJug = "EmptyJug"
        case jugToJug = "JugToJug"
    }

    package static var spec: TLASpec {
        #spec("DieHarder") { scope in
            Extends(.naturals)
            let Jug = scope.parameter(as: Set<String>.self, in: Set<Set<String>>([
                Set<String>(["j1", "j2"]), Set<String>(["small_OF_JUG", "big_OF_JUG"])
            ]))
            let Capacity = scope.parameter(as: [String: Int].self,
                in: Functions(from: Jug, to: Set<Int>([3, 5])))
            let Goal = scope.parameter(as: Int.self, in: Set<Int>([4]))
            let contents = scope.sharedVar(initial: Dictionary<String, Int>.mapping(over: Jug) { _ in 0 })
            Assume(Capacity.keys == Jug && Goal >= 0 && Jug.allSatisfy { j in Capacity[j] > 0 })
            Do(Step.fillJug, over: Jug) { j in contents[j].set(Capacity[j]) }
            Do(Step.emptyJug, over: Jug) { j in contents[j].set(0) }
            Do(Step.jugToJug, over: Jug, Jug) { j, k in
                Guard(j != k)
                If(contents[j] < Capacity[k] - contents[k]) {
                    let amountPoured = contents[j]
                    contents[j].set(0)
                    contents[k] += amountPoured
                } else: {
                    let amountPoured = Capacity[k] - contents[k]
                    contents[j].set(contents[j] - amountPoured)
                    contents[k].set(Capacity[k])
                }
            }
            Invariant("TypeOK") { contents.keys == Jug && Jug.allSatisfy { j in contents[j] >= 0 } }
            Invariant("NotSolved") { Jug.allSatisfy { j in contents[j] != Goal } }
        }
    }
}

package enum DieHarderChecks {
    package typealias Run = DieHarderModel.Machine.ValidationScenario

    package static var mcDieHarder: Run {
        get throws {
            try .run("MCDieHarder",
                     configuration: .init(Jug: ["j1", "j2"], Capacity: ["j1": 3, "j2": 5], Goal: 4),
                     checking: [.TypeOK],
                     expectingViolations: [.NotSolved])
        }
    }

    package static var apDieHarder: Run {
        get throws {
            try .run("APDieHarder",
                     configuration: .init(Jug: ["small_OF_JUG", "big_OF_JUG"], Capacity: ["small_OF_JUG": 3, "big_OF_JUG": 5], Goal: 4),
                     checking: [.TypeOK])
        }
    }

    package static var scenarios: [Run] { get throws { try [mcDieHarder, apDieHarder] } }
}
