// Written by hand by DESIGN.md's rules from Reader and Writer in Senders.swift (every model in the holder that names
// Register), with Register replaced by RegisterStandIn.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct WriterWithRegisterStandIn {
    @Linked var register: RegisterStandIn
    private(set) var wrote = false

    @Action mutating func write() throws {
        try #when(!wrote)
        wrote = true
        try $register.send(.set(v: true))
    }
}

@TLAModel
struct ReaderWithRegisterStandIn {
    @Linked(capacity: 1) var register = RegisterStandIn()
    @Owned private(set) var writer = WriterWithRegisterStandIn(register: \Self.$register)
    private(set) var asked = 0
    private(set) var heardTrue = false

    /// The writer's turn (a process in the TLA+; SwiftTLA sends from an action of a model with members).
    @Action mutating func write() throws {
        try writer.write()
    }

    @Action mutating func ask() throws {
        try #when(asked < 2)
        asked += 1
        try $register.send(.get)
    }

    @Outputs(of: \Self.$register)
    private mutating func registerSaid(_ output: RegisterStandIn.Output) {
        switch output {
        case .value(let v):
            if v {
                heardTrue = true
            }
        }
    }

    @Invariant var onlyFalse: Bool { !heardTrue }
}
