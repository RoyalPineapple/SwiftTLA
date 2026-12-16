import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ActionHelperMachine {
    var input = 0
    var output = 0

    @Action("Repeat") mutating func twice() {
        input += 1
        let input = 10
        output = input
        accumulate()
        self.accumulate()
    }

    private mutating func accumulate() {
        let prior = output
        require(input < 3)
        output = prior + input
        input += 1
    }

    @Action("Sample") mutating func sample() {
        input += 1
        chooseOutput()
    }

    private mutating func chooseOutput() {
        let choice = oneOf([input, input + 1])
        output = choice
    }

    @Action("Relay") mutating func relay() {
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

    @Action("PotentialOverflow") mutating func potentialOverflow() {
        output = 7
        reject(9_223_372_036_854_775_807 + input + 1)
    }

    private mutating func reject(_ amount: Int) { require(false) }
}

@TLAModel
struct ActionHelperUnionMachine {
    struct Open: Hashable, Sendable { let account: Int }
    struct Send: Hashable, Sendable { let amount: Int }
    typealias Block = OneOf<Open, Send>

    var count = 0
    var block: Block = Block.first(Open(account: 0))
    var signer = 0

    @Action("Sign") mutating func sign() {
        count += 1
        broadcast(Block.second(Send(amount: count)), signer: count + 4)
    }

    private mutating func broadcast(_ chosen: Block, signer key: Int) {
        count += 2
        block = chosen
        signer = key
    }
}
