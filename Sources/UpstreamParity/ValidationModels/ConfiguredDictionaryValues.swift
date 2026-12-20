import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConfiguredDictionaryValues: Sendable {
    package struct Configuration {
        @TLADomain(Set<Set<String>>([Set<String>([]), Set<String>(["small"]), Set<String>(["small", "big"])])) package let jugs: Set<String>
        @TLADomain(keys: \Configuration.jugs, values: Set<Int>([3, 5])) package let capacity: [String: Int]
    }

    package struct State {
        package var contents: [String: Int]
    }

    package enum Action: Hashable, Sendable {
        case fill(jug: String)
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
            let Empty = SwiftTLA.Validation {
                Bind(config.jugs, to: Set<String>([]))
                Bind(config.capacity, to: [:])
            }.expectDeadlock(.violated)
            Empty
            let typedEmpty = SwiftTLA.Validation(label: "Typed empty") {
                Bind(config.jugs, to: Set<String>([]))
                // This validation proves the typed empty dictionary, so it spells the type.
                // swiftlint:disable:next syntactic_sugar
                Bind(config.capacity, to: Dictionary<String, Int>())
            }.expectDeadlock(.violated)
            typedEmpty
            let oneJug = SwiftTLA.Validation(label: "One jug") {
                Bind(config.jugs, to: Set<String>(["small"]))
                Bind(config.capacity, to: ["small": 3])
            }
            oneJug
            let twoJugs = SwiftTLA.Validation(label: "Two jugs") {
                Bind(config.jugs, to: Set<String>(["small", "big"]))
                Bind(config.capacity, to: ["small": 3, "big": 5])
            }
            twoJugs
        }
    }
}
