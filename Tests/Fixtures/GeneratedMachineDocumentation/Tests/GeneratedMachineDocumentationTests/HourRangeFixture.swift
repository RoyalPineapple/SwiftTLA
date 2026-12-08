import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum HourRangeFixture {
    struct State {
        var hour: Int = -1
    }

    enum Action: String, CaseIterable, Sendable {
        case tick
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "HourRangeFixture") { state in
            let clock = Algorithm {
                Loop(Action.tick) { state.hour += 1 }
                Invariant("ValidHour") { (0...23).contains(state.hour) }
            }
            clock
        }
    }
}
