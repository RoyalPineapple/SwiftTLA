import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum Counter {
    enum Action: Hashable, Sendable {
        case advance(process: Node)
        case Terminating
    }

    enum Node: String, FiniteTLAValueDomain {
        case only

        static var defaultValue: Self { .only }
        static let finiteValues: [Node] = [.only]

        var tlaValue: TLAValue { .string(rawValue) }
    }

    struct Car: Hashable, Sendable, FormalCollectionElement {
        let floor: Int
        let doorsOpen: Bool
    }

    enum CarID: String, FiniteTLAValueDomain, FormalCollectionElement {
        case one
        case two

        static var defaultValue: Self { .one }
        static let finiteValues: [CarID] = [.one, .two]
    }

    struct State {
        var value = 0
        var cars: FormalDictionary<CarID, Car> = [
            CarID.one: Car(floor: 1, doorsOpen: false),
            CarID.two: Car(floor: 2, doorsOpen: false)
        ]
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let counterAlgorithm = Algorithm(label: "Counting algorithm") {
                Each(Node.all, scoped: { _, process in
                    let visits = process.localVar(initial: 0)
                    Do(Action.Label.advance, when: state.value < 1) {
                        state.value.set(state.value + 1)
                        state.cars[.one].floor.set(2)
                        visits.set(visits + 1)
                        Stop()
                    }
                })
            }
            counterAlgorithm
            let complete = Validation(label: "Complete run") {}.checkingDeadlock(false)
            complete
            let repeated = Validation(label: "Complete run") {}.checkingDeadlock(false)
            repeated
        }
    }
}

let compilation = try Counter.spec.compile()
let scenarios = try Counter.Machine.validationScenarios()
guard compilation.description.algorithms.map(\.name) == ["counterAlgorithm"],
      compilation.description.algorithms.map(\.displayName) == ["Counting algorithm"],
      scenarios.map(\.name) == ["complete", "repeated"],
      scenarios.map(\.displayName) == ["Complete run", "Complete run"] else {
    throw FixtureError.invalidTransition
}
var counter = try Counter.Machine.makeMachine()
try counter.send(.advance(process: .only))
guard counter.state.value == 1,
      counter.state.cars[.one]?.floor == 2,
      counter.state.cars[.one]?.doorsOpen == false else {
    throw FixtureError.invalidTransition
}

private enum FixtureError: Error {
    case invalidTransition
}
