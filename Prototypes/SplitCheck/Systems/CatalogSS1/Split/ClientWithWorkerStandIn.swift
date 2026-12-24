// Written by hand by DESIGN.md's rules from Client in Stop.swift, with Worker replaced by WorkerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct ClientWithWorkerStandIn {
    @Linked var worker = WorkerStandIn()
    private(set) var sent = 0
    private(set) var got = 0

    // The TLA+ client is a process; SwiftTLA refuses a `send` from a process step of a model with members ("A process
    // of a model with members cannot reach them yet"), so each turn is a fair action.
    @Fair @Action mutating func sendFirst() throws {
        try #when(sent == 0)
        sent = 1
        try $worker.send(.job(n: 1))
    }

    @Fair @Action mutating func sendSecond() throws {
        try #when(sent == 1 && got == 1)
        sent = 2
        try $worker.send(.job(n: 2))
    }

    @Outputs(of: \Self.$worker)
    private mutating func workerSaid(_ output: WorkerStandIn.Output) {
        switch output {
        case .done(let n): got = n
        }
    }
}
