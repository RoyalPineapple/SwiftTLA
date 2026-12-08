import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum NativePropertyIdentityModel {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativePropertyIdentity") { state in
            let nativePropertyIdentity = Algorithm(label: "NativePropertyIdentity") {
                Do(Action.advance) {
                    Assign(state.count, to: 1)
                    Stop()
                }
            }
            nativePropertyIdentity
            Invariant("Safe") { state.count == 0 }
            Reachable("AtOne") { state.count == 1 }
            Always("NeverOne", state.count == 0)
        }
    }
}

@TLAModel
enum NativePropertylessModel {
    struct State {
        var count: Int = 0
    }

    enum Action: String, CaseIterable, Sendable {
        case advance
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NativePropertyless") { state in
            let nativePropertyless = Algorithm(label: "NativePropertyless") {
                Do(Action.advance) {
                    Assign(state.count, to: 1)
                    Stop()
                }
            }
            nativePropertyless
        }
    }
}
