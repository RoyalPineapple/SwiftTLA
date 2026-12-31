import SwiftTLA
import SwiftTLAMacros

@TLAModel
public struct SendableInbox<Payload: Sendable> {
    public private(set) var pending: [Payload] = []
    public private(set) var hasAccepted = false

    @Action public mutating func put(_ payload: Payload) throws(Refusal) {
        try #when(pending.count < 2, "full")
        pending.append(payload)
        hasAccepted = true
    }

    @Action public mutating func pop() throws(Refusal) {
        try #when(!pending.isEmpty, "empty")
        pending = Array(pending.dropFirst())
    }

    @Invariant var bounded: Bool { pending.count <= 2 }
}

// The library also exports a regular model. It has no role in the client's Inbox.
@TLAModel
public struct StatusLight {
    public private(set) var lit = false

    @Action public mutating func turnOn() { lit = true }
}
