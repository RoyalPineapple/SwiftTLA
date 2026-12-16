import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum NativePropertyIdentityModel {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativePropertyIdentity") { state in
            Algorithm("nativePropertyIdentity", label: "NativePropertyIdentity") {
                Do(Action.advance) {
                    Assign(state.count, to: 1)
                    Stop()
                }
            }
            Invariant("Safe") { state.count == 0 }
            Reachable("AtOne") { state.count == 1 }
            Always("NeverOne", state.count == 0)
        }
    }
}

@TLAModel(.fixture)
enum NativePropertylessModel {
    @_FixtureState struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativePropertyless") { state in
            Algorithm("nativePropertyless", label: "NativePropertyless") {
                Do(Action.advance) {
                    Assign(state.count, to: 1)
                    Stop()
                }
            }
        }
    }
}
