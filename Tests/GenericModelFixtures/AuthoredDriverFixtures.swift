import SwiftTLA
import SwiftTLAMacros

/// The runtime's driver as an author writes it: a model of any kind, the messages waiting for it, and a step that
/// gives it the oldest one. The model's own turns run as its holder's, as an owned member's do.
@TLAModel
struct AuthoredDriver<Model: LinkedModel> {
    @Owned private(set) var model: Model
    private(set) var inbox: [Model._Input] = []

    @Action mutating func send(_ message: Model._Input) throws {
        try #when(inbox.isEmpty)
        inbox.append(message)
    }

    @Process private static func run() async throws {
        while true { try await deliver() }
    }

    @Step private mutating func deliver() throws {
        try #when(!inbox.isEmpty)
        try model.take(inbox[0])
        inbox.removeFirst()
    }
}

/// The driver of a fading bell: the gate reads `AuthoredDriver` with `FadingBell` for `Model` and exports it as
/// `DrivenBell`.
typealias DrivenBell = AuthoredDriver<FadingBell>
