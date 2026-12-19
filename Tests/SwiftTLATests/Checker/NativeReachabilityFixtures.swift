import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BranchingControl {
    private(set) var value = 0

    @TLAName("branchingControl") @Process
    private static func branch() async throws {
        try await enter()
        try await choose()
    }

    @TLAName("enter") @Step private mutating func enter() {}

    @TLAName("choose") @Step private mutating func choose() throws {
        let selection = try #oneOf(1...2)
        value = selection
    }

    @TLAName("AtMostOne") @Invariant var atMostOne: Bool { value <= 1 }
}

@TLAModel
struct BlockedControl {
    private(set) var value = 0

    @TLAName("blockedControl") @Process
    private static func run() async throws {
        try await wait()
    }

    @TLAName("wait") @Step private mutating func wait() throws {
        try #when(value == 1)
        value = 2
    }
}

@TLAModel
struct InvalidAssumption {
    private(set) var value = 0

    @TLAName("invalidAssumption") @Process
    private static func run() async throws {
        try await advance()
    }

    @TLAName("advance") @Step private mutating func advance() {
        value = 1
    }

    @Assumption var valid: Bool { false }
}
