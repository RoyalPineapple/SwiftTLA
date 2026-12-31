import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct GeneratedStorageAccess {
    private(set) var value = 0

    @TLAName("generatedStorageAccess") @Process private static func run() async throws {
        try await advance()
    }

    @TLAName("advance") @Step private mutating func advance() throws {
        try #when(value < 1)
        value += 1
    }
}

var model = try GeneratedStorageAccess(configuredWith: .init())
model.snapshot = model
model.position = .finished

func inspect(_ actor: GeneratedStorageAccess.Actor) async {
    _ = await actor.machine
}
