import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum InvalidObservedModelState {
  struct State { var count = 0 }
  var count = 0 {
    didSet {}
  }

  static var spec: TLASpec {
    #spec(State.self) { state in
      Invariant("Safe") { state.count == 0 }
    }
  }
}
