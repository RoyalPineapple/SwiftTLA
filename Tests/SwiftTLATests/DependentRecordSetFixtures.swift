import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum DependentRecordSetModel {
    struct Pair: Hashable, Sendable {
        let first: Int
        let second: Int
        static func == (lhs: Self, rhs: Self) -> Bool { lhs.first == rhs.first }
        func hash(into hasher: inout Hasher) { hasher.combine(first) }
    }

    struct Configuration {
        @TLADomain(IntRange(0, through: 4)) package let maximum: Int
    }

    struct State {
        var pair: Pair
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "DependentRecordSetModel") { (initialScope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: initialScope,
                pair: .oneOf(Set<Int>([0, 1, 2, 3, 4]).filtering {
                $0 <= config.maximum
            }.flatMapping { first in
                IntRange(0, through: first).mapping {
                    Pair.expression(first: first, second: $0)
                }
            }.filtering { $0.first + $0.second <= config.maximum }))

            Do(Action.stay) { Assign(state.pair, to: state.pair) }
            SwiftTLA.Validation("zero", label: "Zero") {
                Bind(config.maximum, to: 0)
            }
            SwiftTLA.Validation("four", label: "Four") {
                Bind(config.maximum, to: 4)
            }
        }
    }
}
