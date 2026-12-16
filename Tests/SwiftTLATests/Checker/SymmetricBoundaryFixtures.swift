import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SymmetricBoundary {
    enum Member: String, FiniteTLAValueDomain {
        case a, b
        static var defaultValue: Self { .a }
        static let finiteValues: [Self] = [.a, .b]
    }

    @_FixtureConfiguration struct Configuration {
        let includeFailure: Bool
    }

    @_FixtureState struct State {
        var owner: Member
        var stage: Int
    }

    enum Action: Hashable, Sendable {
        case advance(member: Member)
        case outside(member: Member)
        case reverse(member: Member)
        case fault(member: Member)
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self) { (scope: SpecificationScope, config: Configuration.Fields) in
            let state = State.initially(in: scope, owner: .oneOf(Member.all), stage: .value(0))
            Do(Action.Label.advance, over: Member.all) { member in
                Guard(state.owner == member && state.stage == 0)
                state.stage.set(1)
            }
            Do(Action.Label.outside, over: Member.all) { member in
                Guard(state.owner == member && state.stage == 0)
                state.stage.set(2)
            }
            Do(Action.Label.reverse, over: Member.all) { member in
                Guard(state.owner == member && state.stage == 1)
                state.stage.set(0)
            }
            Do(Action.Label.fault, over: Member.all) { member in
                Guard(config.includeFailure && state.owner == member && state.stage == 1)
                state.stage.set(1 / (state.stage - 1))
            }
            Constraint(state.stage <= 1)
            ActionConstraint(on: state.stage) { before, after in before <= after }
            WeakFairnessNext(on: state.stage)
            Reachable("Reached") { state.stage == 1 }
            Invariant("Nonnegative") { state.stage >= 0 }
            StateView("stageOnly", state.stage)
            let target = Instance(of: FairRefinementTarget.Machine.self) { Bind(\.N, to: 1) }
            Refinement("ProgressMapping", instance: target, behavior: .initialAndNext) {
                Map(\.value, from: state.stage)
            }
        }
    }
}
