import SwiftTLA
import SwiftTLAMacros

// attack630 A2 (second form). As AttackRoom, but the echo also has a process step that would say hi on its own while
// `wake`, which nothing sets. `wake` is private and never leaves, so the rules drop it and free the step (R3, R4):
// the stand-in may say hi on its own (unfair). That is the shape P1 needs to cover the harness's drains.
// Planted (generator bug): the stand-in's ping may say hi twice, so it needs room for 2 in the outbox.

@TLAModel
struct Echo3 {
    @Outputs
    enum Output: Hashable, Sendable {
        case hi
    }

    private(set) var wake = false

    @Action mutating func ping() {
        outputs.hi()
    }

    @Process private static func work() async throws {
        while true {
            try await chirp()
        }
    }

    @Step private mutating func chirp() throws {
        try #when(wake)
        outputs.hi()
    }
}

@TLAModel
struct Sender3 {
    @Linked(capacity: 2) var echo = Echo3()
    private(set) var sent = 0
    private(set) var heard = 0

    @Action mutating func call() throws {
        try #when(sent < 4)
        sent += 1
        try $echo.send(.ping)
    }

    @Outputs(of: \Self.$echo)
    private mutating func echoSaid(_ output: Echo3.Output) {
        switch output {
        case .hi: heard += 1
        }
    }

    @Invariant var atMostThreeUnanswered: Bool { sent - heard <= 3 }
}
