import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct BranchingControl {
    var value = 0

    @Process("branchingControl")
    mutating func branch() async {
        await enter()
        await choose()
    }

    @TLAName("enter") mutating func enter() {}

    @TLAName("choose") mutating func choose() {
        let selection = oneOf(1...2)
        value = selection
    }

    @Invariant("AtMostOne") var atMostOne: Bool { value <= 1 }
}

@TLAModel
struct BlockedControl {
    var value = 0

    @Process("blockedControl")
    mutating func run() async {
        await wait()
    }

    @TLAName("wait") mutating func wait() {
        require(value == 1)
        value = 2
    }
}

@TLAModel
struct InvalidAssumption {
    var value = 0

    @Process("invalidAssumption")
    mutating func run() async {
        await advance()
    }

    @TLAName("advance") mutating func advance() {
        value = 1
    }

    @Assumption var valid: Bool { false }
}
