import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ActionHelperMachine {
    private(set) var input = 0
    private(set) var output = 0

    @TLAName("Repeat") @Action mutating func twice() throws {
        input += 1
        let input = 10
        output = input
        try accumulate()
        try self.accumulate()
    }

    private mutating func accumulate() throws {
        let prior = output
        try require(input < 3)
        output = prior + input
        input += 1
    }

    @TLAName("Sample") @Action mutating func sample() throws {
        input += 1
        try chooseOutput()
    }

    private mutating func chooseOutput() throws {
        let choice = try oneOf([input, input + 1])
        output = choice
    }

    @TLAName("Relay") @Action mutating func relay() {
        input += 1
        relayValues(input + 2, right: input + 9)
    }

    private mutating func relayValues(_ left: Int, right: Int) {
        input += 2
        record(left, right: right + input)
    }

    private mutating func record(_ left: Int, right: Int) {
        input += 10
        output = 100 * left + right
    }
}

@TLAModel
struct ActionHelperUnionMachine {
    struct Open: Hashable, Sendable { let account: Int }
    struct Send: Hashable, Sendable { let amount: Int }
    typealias Block = OneOf<Open, Send>

    private(set) var count = 0
    private(set) var block: Block = Block.first(Open(account: 0))
    private(set) var signer = 0

    @TLAName("Sign") @Action mutating func sign() {
        count += 1
        broadcast(Block.second(Send(amount: count)), signer: count + 4)
    }

    private mutating func broadcast(_ chosen: Block, signer key: Int) {
        count += 2
        block = chosen
        signer = key
    }
}
