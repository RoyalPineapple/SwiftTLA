import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum GeneratedSkipFrameModel {
    @_FixtureState struct State {
        var value: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case stay
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "GeneratedSkipFrameModel") { state in
            Do(Action.stay) { Skip() }
            Invariant("Preserved") { state.value == 0 }
        }
    }
}
