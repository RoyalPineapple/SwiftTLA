import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BranchingControl {
    var value = 0

    @Process("branchingControl")
    static func branch() async throws {
        try await enter()
        try await choose()
    }

    @TLAName("enter") mutating func enter() {}

    @TLAName("choose") mutating func choose() throws {
        let selection = try oneOf(1...2)
        value = selection
    }

    @Invariant("AtMostOne") var atMostOne: Bool { value <= 1 }
}

@TLAModel
struct BlockedControl {
    var value = 0

    @Process("blockedControl")
    static func run() async throws {
        try await wait()
    }

    @TLAName("wait") mutating func wait() throws {
        try require(value == 1)
        value = 2
    }
}

@TLAModel
struct InvalidAssumption {
    var value = 0

    @Process("invalidAssumption")
    static func run() async throws {
        try await advance()
    }

    @TLAName("advance") mutating func advance() {
        value = 1
    }

    @Assumption var valid: Bool { false }
}
