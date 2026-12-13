import SwiftTLA
import SwiftTLAMacros

// These names are live in the file that receives the macro expansion.
private enum Int { case local }
private enum Bool { case local }
private enum String { case local }

@TLAModel
private enum PrimitiveShadowingModel {
    struct State {
        var count = 0
        var ready = false
        var note: Swift.String = "idle"
    }

    enum Action: Swift.String, CaseIterable, Sendable { case advance }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.advance, when: !state.ready) {
                state.count += 1
                state.ready.set(true)
                state.note.set("ready")
            }
        }
    }
}

func checkPrimitiveShadowing() throws {
    let _: (Int, Bool, String) = (.local, .local, .local)
    var machine = try PrimitiveShadowingModel.Machine.makeMachine()
    try machine.send(.advance)

    let count: Swift.Int = machine.state.count
    let ready: Swift.Bool = machine.state.ready
    let note: Swift.String = machine.state.note
    guard count == 1, ready, note == "ready" else { throw PrimitiveShadowingError.invalidTransition }
    print("Primitive shadowing passed")
}

private enum PrimitiveShadowingError: Error {
    case invalidTransition
}
