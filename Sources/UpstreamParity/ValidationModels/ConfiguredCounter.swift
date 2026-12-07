import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum ConfiguredCounter {
    package enum Process: String, FiniteTLAValueDomain { case only }

    package struct Configuration {
        @TLADomain(IntRange(1, through: 100)) package let limit: Int
        package let stopAtLimit: Bool
    }

    package struct State {
        package var value: Int = 0
        package var previous: Int = 0
        package var copied: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            let Counter = Algorithm {
                Each(Process.all) { _ in
                    Do(Action.advance, when: state.value < config.limit) {
                        let saved = state.value
                        Assign(state.value, to: state.value + 1)
                        Assign(state.previous, to: saved)
                        Assign(state.copied, to: state.value)
                        Assert(state.previous == saved && state.copied == saved + 1)
                        If(config.stopAtLimit && state.value == config.limit) {
                            Stop()
                        } else: {
                            Goto(Action.advance)
                        }
                    }
                }
            }
            Counter
            Invariant("OrderedCopy") { state.copied == state.value }
            Invariant("Bounded") { state.value <= config.limit }
            Reachable("AtLimit") { state.value == config.limit }
            let completesAtTwo = SwiftTLA.Validation(label: "Completes at two") {
                Bind(config.limit, to: 2)
                Bind(config.stopAtLimit, to: true)
            }
            completesAtTwo
            let deadlocksAtFour = SwiftTLA.Validation(label: "Deadlocks at four") {
                Bind(config.limit, to: 4)
                Bind(config.stopAtLimit, to: false)
            }.expectDeadlock(.violated)
            deadlocksAtFour
        }
    }
}
