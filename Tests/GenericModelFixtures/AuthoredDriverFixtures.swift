import SwiftTLA
import SwiftTLAMacros

/// The runtime's driver as an author writes it: a model of any kind, the messages waiting for it, a step that gives
/// it the oldest one, and a step that runs one of its turns. The driver runs the model's turns itself, so a message
/// can arrive at any time.
@TLAModel
struct AuthoredDriver<Model: LinkedModel> {
    @Owned private(set) var model: Model
    private(set) var inbox: [Model._Input] = []

    @Action mutating func send(_ message: Model._Input) throws {
        try #when(inbox.isEmpty)
        inbox.append(message)
    }

    @Process private static func deliverAll() async throws {
        while true { try await deliver() }
    }

    @Process private static func work() async throws {
        while true { try await runTurn() }
    }

    @Step private mutating func deliver() throws {
        try #when(!inbox.isEmpty)
        try model.take(inbox[0])
        inbox.removeFirst()
    }

    /// The oldest message is one the model takes: otherwise it waits in the inbox for ever.
    @Invariant var frontIsAccepted: Bool { inbox.isEmpty || model.accepts(inbox[0]) }

    @Step private mutating func runTurn() throws {
        let turn = try #oneOf(model.turns)
        try model.run(turn)
    }
}

/// The driver of a fading bell: the gate reads `AuthoredDriver` with `FadingBell` for `Model` and exports it as
/// `DrivenBell`.
typealias DrivenBell = AuthoredDriver<FadingBell>
