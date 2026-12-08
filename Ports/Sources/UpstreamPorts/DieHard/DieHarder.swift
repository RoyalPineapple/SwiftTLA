// The jug puzzle uses a set of jugs with different capacities and permits a pour between two
// jugs.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/DieHard/DieHarder.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum DieHarderModel {
    package struct Configuration {
        @TLAName("Jug") package let jugs: Set<FormalString>
        @TLAName("Capacity") @TLADomain(keys: \Configuration.jugs, values: Int.all)
        package let capacities: [FormalString: Int]
        @TLAName("Goal") package let goal: Int
    }

    package struct State {
        package var contents: [FormalString: Int]
    }

    package enum Action: Hashable, Sendable {
        @TLAName("FillJug") case fillJug(j: FormalString)
        @TLAName("EmptyJug") case emptyJug(j: FormalString)
        @TLAName("JugToJug") case jugToJug(j: FormalString, k: FormalString)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DieHarder") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.naturals)
            let state = State.initially(in: scope,
                contents: .value(Dictionary<FormalString, Int>.mapping(over: config.jugs) { _ in 0 }))
            Assume(config.capacities.keys == config.jugs && config.goal >= 0 && config.jugs.allSatisfy { j in config.capacities[j] > 0 })
            Do(Action.Label.fillJug, over: config.jugs) { j in state.contents[j].set(config.capacities[j]) }
            Do(Action.Label.emptyJug, over: config.jugs) { j in state.contents[j].set(0) }
            Do(Action.Label.jugToJug, over: config.jugs, config.jugs) { j, k in
                Guard(j != k)
                If(state.contents[j] < config.capacities[k] - state.contents[k]) {
                    let amountPoured = state.contents[j]
                    state.contents[j].set(0)
                    state.contents[k] += amountPoured
                } else: {
                    let amountPoured = config.capacities[k] - state.contents[k]
                    state.contents[j].set(state.contents[j] - amountPoured)
                    state.contents[k].set(config.capacities[k])
                }
            }
            Invariant("TypeOK") { state.contents.keys == config.jugs && config.jugs.allSatisfy { j in state.contents[j] >= 0 } }
            Invariant("NotSolved") { config.jugs.allSatisfy { j in state.contents[j] != config.goal } }
        }
    }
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
