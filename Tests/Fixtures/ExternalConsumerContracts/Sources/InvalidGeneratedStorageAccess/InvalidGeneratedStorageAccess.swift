import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GeneratedStorageAccess {
    var value = 0

    @Process("generatedStorageAccess") mutating func run() async throws {
        try await advance()
    }

    @TLAName("advance") mutating func advance() throws {
        try require(value < 1)
        value += 1
    }
}

let generatedMachine = try GeneratedStorageAccess.Machine.makeMachine()
_ = generatedMachine._execution

func inspect(_ actor: GeneratedStorageAccess.Machine.Actor) async {
    _ = await actor.machine
}
