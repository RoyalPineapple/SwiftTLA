// Written by hand by DESIGN.md's rules from Pinger in PingPong.swift, with Ponger replaced by PongerStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PingerWithPongerStandIn {
    @Linked(capacity: 2) var ponger = PongerStandIn()
    private(set) var started = false
    private(set) var stopped = false
    private(set) var heardBye = false

    // Process steps in the TLA+; SwiftTLA sends from an action of a model with members.
    @Fair @Action mutating func start() throws {
        try #when(!started)
        started = true
        try $ponger.send(.ping)
    }

    @Fair @Action mutating func stop() throws {
        try #when(heardBye && !stopped)
        stopped = true
        try $ponger.send(.bye)
    }

    @Outputs(of: \Self.$ponger)
    private mutating func pongerSaid(_ output: PongerStandIn.Output) throws {
        switch output {
        case .ping:
            if !stopped {
                try $ponger.send(.ping)
            }
        case .bye:
            heardBye = true
        }
    }

    @Eventually var inputLeadsToIdle: Bool { started && pendingDeliveries.isEmpty }
}
