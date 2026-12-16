import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum SwiftHelperArgumentsModel: Sendable {
    @_FixtureState struct State {
        var largest: Int = 9_223_372_036_854_775_807
        var divisor: Int = 0
        var result: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case competingFailures
        case unusedFailure
        case skipped
        case success
        case formal
    }

    static func second(_ first: Int, _ second: Int) -> Int { second }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            FormalDefinition("FormalSecond", parameters: [.value("left"), .value("right")],
                body: StateExpr.variable("right"))
            Do(Action.competingFailures) {
                Assign(state.result, to: second(state.largest + 1, 1 / state.divisor))
            }
            Do(Action.unusedFailure) {
                Assign(state.result, to: second(state.largest + 1, 7))
            }
            Do(Action.skipped) {
                Assign(state.result, to: If(state.divisor == 0, then: 7,
                    else: second(state.largest + 1, 1 / state.divisor)))
            }
            Do(Action.success) {
                Assign(state.result, to: second(state.largest, 7))
            }
            Do(Action.formal) {
                Assign(state.result, to: FormalCall(as: Int.self, "FormalSecond", state.largest + 1, 7))
            }
        }
    }
}
