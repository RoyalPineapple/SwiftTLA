import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConfiguredDictionaryValues: Sendable {
    package struct Configuration {
        @TLADomain(Set<Set<FormalString>>([Set<FormalString>([]), Set<FormalString>(["small"]), Set<FormalString>(["small", "big"])])) package let jugs: Set<FormalString>
        @TLADomain(keys: \Configuration.jugs, values: Set<Int>([3, 5])) package let capacity: [FormalString: Int]
    }

    package struct State {
        package var contents: [FormalString: Int]
    }

    package enum Action: Hashable, Sendable {
        case fill(jug: FormalString)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope,
                contents: .value(config.capacity))

            Do(Action.Label.fill, over: config.jugs) { jug in
                Assign(state.contents[jug], to: config.capacity[jug])
            }
            Invariant("total") { Functions(from: config.jugs, to: Set<Int>([3, 5])).contains(state.contents) }
            Invariant("sameKey") {
                ForAll(in: config.jugs, and: config.jugs) { first, second in
                    first != second || state.contents[first] == state.contents[second]
                }
            }
            Invariant("hasCapacity") {
                Exists(in: config.jugs, and: Set<Int>([3, 5])) { jug, amount in state.contents[jug] == amount } == !config.jugs.isEmpty
            }
            SwiftTLA.Validation("Empty") {
                Bind(config.jugs, to: Set<FormalString>([]))
                Bind(config.capacity, to: [:])
            }.expectDeadlock(.violated)
            SwiftTLA.Validation("typedEmpty", label: "Typed empty") {
                Bind(config.jugs, to: Set<FormalString>([]))
                Bind(config.capacity, to: Dictionary<FormalString, Int>())
            }.expectDeadlock(.violated)
            SwiftTLA.Validation("oneJug", label: "One jug") {
                Bind(config.jugs, to: Set<FormalString>(["small"]))
                Bind(config.capacity, to: ["small": 3])
            }
            SwiftTLA.Validation("twoJugs", label: "Two jugs") {
                Bind(config.jugs, to: Set<FormalString>(["small", "big"]))
                Bind(config.capacity, to: ["small": 3, "big": 5])
            }
        }
    }
}
