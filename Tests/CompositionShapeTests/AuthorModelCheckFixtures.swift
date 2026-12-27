import SwiftTLA
import SwiftTLAMacros

// Broken twins of the linked shapes the composed Checker checks (AuthorModelCheckTests): each is its shape with one
// more claim, `neverHeard`, which the shape breaks once the holder hears its member.

@TLAModel
struct T_L1_NLN_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var m = M_NLN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $m.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NLN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct T_L1_NNN_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var m = M_NNN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $m.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_NNN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct T_L1_PNN_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Linked var m = M_PNN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $m.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$m)
    private mutating func memberSaid(_ output: M_PNN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WL_L1_NLN_Broken {
    @Linked var p = P_WL_L1_NLN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $p.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_L1_NLN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WL_L1_NNN_Broken {
    @Linked var p = P_WL_L1_NNN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $p.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_L1_NNN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WL_L1_PNN_Broken {
    @Linked var p = P_WL_L1_PNN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try $p.send(.ring)
        sent = true
    }
    @Outputs(of: \Self.$p)
    private mutating func parentSaid(_ output: P_WL_L1_PNN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Reachable var done: Bool { heard }
    @Eventually var settles: Bool { heard }
    @Invariant var neverHeard: Bool { !heard }
}
