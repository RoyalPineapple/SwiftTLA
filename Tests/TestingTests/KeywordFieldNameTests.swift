import SwiftTLA
import SwiftTLAMacros
import SwiftTLATesting
import Testing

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

@Suite("A record field may be a Swift keyword")
struct KeywordFieldNameTests {
    @Test("the gate reads plain call labels and escaped member reads as the same field")
    func checks() async throws {
        let report = try await #check(KeywordFields.self)
        #expect(report.outcome == .held)
        #expect(report.distinctStates == 2)
    }
}
