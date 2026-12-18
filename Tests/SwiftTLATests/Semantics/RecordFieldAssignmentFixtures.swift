import SwiftTLA
import SwiftTLAMacros

@TLAName("RecordFieldAssignment") @TLAModel
struct RecordFieldAssignmentModel {
    struct Packet: Hashable, Sendable {
        var count: Int
        var ready: Bool
    }

    struct Envelope: Hashable, Sendable {
        var packet: Packet
        let untouched: Int
    }

    private(set) var envelope: Envelope = Envelope(packet: Packet(count: 0, ready: false), untouched: 7)
    private(set) var savedCount: Int = -1

    // An independent step: its writes compose in order. A step of an Algorithm is a PlusCal
    // label, which assigns each variable, record fields included, at most once.
    @Action mutating func advance() {
        let saved = envelope
        envelope.packet.count = 1
        envelope.packet.count = envelope.packet.count + 1
        envelope.packet.ready = true
        savedCount = saved.packet.count
    }

    @TLAName("Bounded") @Invariant var bounded: Bool { envelope.packet.count <= 2 }
}
