import SwiftTLA
import SwiftTLAMacros

let dynamicName = "DynamicModelName"

@TLAModel
enum InvalidDynamicModelName {
  struct State { var count = 0 }
  static var spec: TLASpec {
    #spec(State.self, named: dynamicName) { state in
      Invariant("Safe") { state.count == 0 }
    }
  }
}
