import SwiftTLA
import SwiftTLAMacros

/// Answers a question at once.
@TLAModel
struct AskedDesk {
    @Outputs enum Output: Hashable, Sendable { case pong }

    private(set) var asked = false

    @Action mutating func ping() {
        outputs.pong()
    }

    @Action mutating func ask() -> Bool {
        asked = true
        return true
    }
}

/// Holds a link of its own and asks it from its process, while a ring may come in at any time: the clerk takes the
/// ring between two of its process steps, as any linked member does, even before it has asked the desk.
@Fair @TLAModel
struct AskingClerk {
    @Outputs enum Output: Hashable, Sendable { case done }

    private(set) var rung = false
    private(set) var reply = false
    @Linked var desk: AskedDesk

    @Action mutating func ring() {
        rung = true
    }

    @Process private static func run() async throws {
        let answer = try await desk.ask()
        try await finish(answer)
    }

    @Step private mutating func finish(_ answer: Bool) throws {
        try #when(rung)
        reply = answer
        outputs.done()
    }
}

/// Rings the clerk once and hears when it is done.
@TLAModel
struct ClerkCaller {
    @Outputs enum Output: Hashable, Sendable { case heard }

    @Linked var desk = AskedDesk()
    @Linked var clerk = AskingClerk(desk: \Self.$desk)
    private(set) var sent = false
    private(set) var heard = false

    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $clerk.send(.ring)
        sent = true
    }

    @Outputs(of: \Self.$clerk)
    private mutating func clerkSaid(_ output: AskingClerk.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }

    @Outputs(of: \Self.$desk)
    private mutating func deskSaid(_ output: AskedDesk.Output) {
        switch output {
        case .pong: break
        }
    }

    @Reachable var done: Bool { heard }
}
