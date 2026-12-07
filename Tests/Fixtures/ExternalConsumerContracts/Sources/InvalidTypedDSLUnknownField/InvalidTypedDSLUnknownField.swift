import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum InvalidTypedDSLUnknownField {
  struct State { var cars: FormalDictionary<CarID, Car> = [CarID.one: Car(floor: 0)] }
  enum Action: String, CaseIterable, Sendable {
    case advance, Terminating
  }

  enum CarID: String, FiniteTLAValueDomain, FormalCollectionElement {
    case one
    static var defaultValue: Self { .one }
    static let finiteValues: [Self] = [.one]
  }

  struct Car: Hashable, Sendable, FormalCollectionElement {
    let floor: Int
  }

  static var spec: TLASpec {
    #spec(State.self, actions: Action.self) { state in
      let invalidTypedDSLUnknownField = Algorithm(label: "InvalidTypedDSLUnknownField") {
        Do(Action.advance) {
          Assign(state.cars[.one].person, to: 2)
        }
      }
      invalidTypedDSLUnknownField
    }
  }
}
