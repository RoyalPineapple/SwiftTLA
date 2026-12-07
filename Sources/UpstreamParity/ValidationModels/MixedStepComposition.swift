import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum MixedStepComposition {
    package enum Process: String, FiniteTLAValueDomain { case only }

    package struct State {
        package var value: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable {
        case reset
        case advance
        case Terminating
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            let Advance = Algorithm {
                Each(Process.all, scoped: { _, process in
                    let advanced = process.localVar(initial: false)
                    Do(Action.advance, when: state.value < 2) {
                        If(advanced) {
                            Assign(state.value, to: 2)
                        } else: {
                            Assign(state.value, to: 1)
                        }
                        Assign(advanced, to: true)
                        Goto(Action.advance)
                    }
                })
            }
            Advance
            Do(Action.reset, when: state.value == 1) {
                Assign(state.value, to: 0)
            }
            let Complete = Validation {}.expectDeadlock(.violated)
            Complete
        }
    }
}
