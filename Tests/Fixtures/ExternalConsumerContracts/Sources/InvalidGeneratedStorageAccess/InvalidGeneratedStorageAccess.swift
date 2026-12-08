import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum GeneratedStorageAccess {
  struct State { var value = 0 }
  enum Action: String, CaseIterable, Sendable {
    case advance, Terminating
  }

  static var spec: TLASpec {
    #spec(State.self, actions: Action.self) { state in
      let generatedStorageAccess = Algorithm(label: "GeneratedStorageAccess") {
        Do(Action.advance, when: state.value < 1) {
          state.value.set(state.value + 1)
        }
      }
      generatedStorageAccess
    }
  }
}

let generatedMachine = try GeneratedStorageAccess.Machine.makeMachine()
_ = generatedMachine._execution

func inspect(_ actor: GeneratedStorageAccess.Machine.Actor) async {
  _ = await actor.machine
}
