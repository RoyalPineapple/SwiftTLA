import SwiftTLA
import SwiftTLAMacros

@Outputs enum BoundaryAnswer: Hashable, Sendable { case answer(number: Int) }

@TLAModel(outputs: BoundaryAnswer.self)
struct BoundaryResponder {
    private(set) var unused = 0

    @Action mutating func ask() throws {
        let bit = try #oneOf(0...1)
        let number = try #oneOf(1...2)
        unused = bit
        outputs.answer(number: number)
    }
}

@TLAModel
struct BoundaryRequester {
    @Linked var peer = BoundaryResponder()
    private(set) var sent = false
    private(set) var reply = 0

    @Action mutating func send() throws {
        try #when(!sent)
        sent = true
        try $peer.send(.ask)
    }

    @Outputs(of: \Self.$peer)
    private mutating func receive(_ output: BoundaryAnswer) {
        switch output {
        case .answer(let number): reply = number
        }
    }

    @Reachable var received: Bool { reply == 2 }
}
