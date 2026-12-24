// Broken twins of the owned shapes: each is its shape with an invariant that fails once the holder hears its member,
// so its check ends in a counterexample whose trace both checkers must find alike.
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct T_O1_NNN_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_NNN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_NNN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WO_O1_NNN_Broken {
    @Owned private(set) var p = P_WO_O1_NNN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_NNN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct T_O1_NON_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_NON()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_NON.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WO_O1_NON_Broken {
    @Owned private(set) var p = P_WO_O1_NON()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_NON.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct T_O1_PNN_Broken {
    @Outputs enum Output: Hashable, Sendable { case heard }
    @Owned private(set) var m = M_PNN()
    private(set) var sent = false
    private(set) var heard = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        m.ring()
        sent = true
    }
    @Outputs(of: \Self.m)
    private mutating func memberSaid(_ output: M_PNN.Output) {
        switch output {
        case .done:
            heard = true
            outputs.heard()
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}

@TLAModel
struct WO_O1_PNN_Broken {
    @Owned private(set) var p = P_WO_O1_PNN()
    private(set) var heard = false
    private(set) var sent = false
    @Fair @Action mutating func ring() throws {
        try #when(!sent)
        try p.ring()
        sent = true
    }
    @Outputs(of: \Self.p)
    private mutating func parentSaid(_ output: P_WO_O1_PNN.Output) {
        switch output {
        case .heard: heard = true
        }
    }
    @Invariant var neverHeard: Bool { !heard }
}
