// Written by hand by DESIGN.md's rules from RetryingClient in Promise.swift, with Server replaced by ServerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct RetryingClientWithServerStandIn {
    @Linked var server = ServerStandIn()
    private(set) var sent = 0
    private(set) var wrongAnswer = false

    @Action mutating func send() throws {
        try #when(sent < 2)
        sent += 1
        try $server.send(.job(n: 1))
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: ServerStandIn.Output) {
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
