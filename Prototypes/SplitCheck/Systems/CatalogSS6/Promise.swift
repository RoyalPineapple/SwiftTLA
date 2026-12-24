import SwiftTLA
import SwiftTLAMacros

// Catalog SS6 (soundness/attack-safety/models/a4/Promise.tla): a derived promise that the real system breaks
// harmlessly. The server compares an incoming number with the one it holds and handles a repeat on purpose. The
// derived promise (from the comparison `n == held`): the client never sends a number the server holds. The client
// retries: it sends job 1, and may send it again. Its claim: every answer names a number it sent (1).

@TLAModel
struct Server {
    @Outputs
    enum Output: Hashable, Sendable {
        case ok(n: Int)
        case again(n: Int)
    }

    private(set) var held = 0

    @Action mutating func job(@In(0...1) n: Int) {
        if n == held {
            outputs.again(n: n)
        } else {
            held = n
            outputs.ok(n: n)
        }
    }
}

@TLAModel
struct RetryingClient {
    @Linked var server = Server()
    private(set) var sent = 0
    private(set) var wrongAnswer = false

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $server.send(.job(n: 1))
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: Server.Output) {
        switch output {
        case .ok(let n):
            if n != 1 {
                wrongAnswer = true
            }
        case .again(let n):
            if n != 1 {
                wrongAnswer = true
            }
        }
    }

    @Invariant var answersMatch: Bool { !wrongAnswer }
}
