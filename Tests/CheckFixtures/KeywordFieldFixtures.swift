import SwiftTLA
import SwiftTLAMacros

/// A record whose fields are Swift keywords, as in TLA+ records with a `Type` or `protocol` field.
/// Swift needs backticks on the declarations and on member reads, but not on call labels.
@TLAModel
public struct KeywordFields {
    public struct Packet: Hashable, Sendable {
        public let `Type`: Int
        public let `protocol`: Int
    }

    public private(set) var sent: Set<Packet> = []

    @Action public mutating func send() throws {
        try #when(sent.isEmpty)
        sent.insert(Packet(Type: 1, protocol: 2))
    }

    @Invariant var typed: Bool { sent.allSatisfy { $0.`Type` == 1 && $0.`protocol` == 2 } }
}
