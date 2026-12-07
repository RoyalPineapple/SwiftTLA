import SwiftTLA
import SwiftTLAMacros

final class MutableReferenceState {}

@TLAModel
enum InvalidModelStoredState {
  struct State { var count = 0 }
  let reference = MutableReferenceState()

  static var spec: TLASpec {
    #spec(State.self) { state in
      Invariant("Safe") { state.count == 0 }
    }
  }
}
