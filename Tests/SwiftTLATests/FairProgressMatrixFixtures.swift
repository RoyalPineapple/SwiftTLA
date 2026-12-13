import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum FairProgressMatrix {
    struct State { var position: Int = 0 }
    struct Configuration {
        @TLADomain(IntRange(0, through: 2)) let rule: Int
        @TLADomain(IntRange(2, through: 3)) let stateLimit: Int
        @TLADomain(IntRange(2, through: 3)) let edgeLimit: Int
    }
    enum Action: String, CaseIterable, Sendable { case freeStep, weakStep, strongStep }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { state, config in
            Do(Action.freeStep, when: config.rule == 0 && state.position < 3) {
                state.position += 1
            }
            let weakStep = Do(Action.weakStep, when: config.rule == 1 && state.position < 3) {
                state.position += 1
            }
            let strongStep = Do(Action.strongStep, when: config.rule == 2 && state.position < 3) {
                state.position += 1
            }
            WeakFairness(weakStep)
            StrongFairness(strongStep)
            Constraint(state.position <= config.stateLimit)
            ActionConstraint(on: state.position) { _, after in after <= config.edgeLimit }
            Invariant("avoidOne") { state.position != 1 }
            Always("alwaysAvoidOne", state.position != 1)
            Eventually("reachEnd", state.position == 3)
            LeadsTo("startToEnd", state.position == 0, state.position == 3)
            AlwaysEventually("returnToEnd", state.position == 3)
            EventuallyAlways("stayAtEnd", state.position == 3)
        }
    }
}
