import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum SampledEvidenceMutationModel {
    struct Configuration {
        @TLADomain(IntRange(0, through: 3)) package let rejectedValue: Int
    }

    struct State { var value: Int = -1 }

    enum Action: Hashable, Sendable {
        case choose(value: Int)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.Label.choose, over: Set<Int>([0, 1, 2])) { choice in
                state.value.set(choice)
            }
            Invariant("Allowed") { state.value != config.rejectedValue }
        }
    }
}
