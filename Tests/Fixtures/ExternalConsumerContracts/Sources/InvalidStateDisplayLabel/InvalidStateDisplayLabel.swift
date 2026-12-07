import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum InvalidStateDisplayLabel {
    struct State {
        @TLAName(label: "") var count = 0
    }

    static var spec: TLASpec {
        #spec(State.self) { state in Invariant("Safe") { state.count == 0 } }
    }
}
