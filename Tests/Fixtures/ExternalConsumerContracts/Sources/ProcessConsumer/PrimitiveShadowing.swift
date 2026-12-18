import SwiftTLA
import SwiftTLAMacros

// These names are live in the file that receives the macro expansion.
private enum Int { case local }
private enum Bool { case local }
private enum String { case local }

@TLAModel
private struct PrimitiveShadowingModel {
    private(set) var count = 0
    private(set) var ready = false
    private(set) var note: Swift.String = "idle"

    @Action("advance") mutating func advance() throws {
        try require(!ready)
        count += 1
        ready = true
        note = "ready"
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
