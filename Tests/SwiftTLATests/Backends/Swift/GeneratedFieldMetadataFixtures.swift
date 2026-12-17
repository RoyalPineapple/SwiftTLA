import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// One field of each kind has three different names. Its neighbor has one name.
@TLAModel(.fixture)
enum ThreeNameFields {
    @_FixtureConfiguration struct Configuration {
        @TLAName("Limit") @TLAName(label: "Visit limit") @TLADomain(IntRange(0, through: 2)) let maximum: Int
        let enabled: Bool
    }

    @_FixtureState struct State {
        @TLAName("visit_count") @TLAName(label: "Visits so far") var visits: Int = 0
        var closed: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case visit
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (state: State.Fields, config: Configuration.Fields) in
            Do(Action.visit, when: config.enabled && state.visits < config.maximum) {
                state.visits.set(state.visits + 1)
            }
            Invariant("WithinLimit", label: "Within the limit") { state.visits <= config.maximum }
            Invariant("Nonnegative") { state.visits >= 0 }
        }
    }
}
