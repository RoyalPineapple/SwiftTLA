import SwiftTLA
import SwiftTLAMacros

@Outputs enum ChimeReply { case heard(count: Int) }

@TLAModel(outputs: ChimeReply.self)
struct DoubleChime {
    private(set) var heard = 0

    @Action mutating func hear() throws {
        heard += 2 // The chime counts a single ring twice.
        outputs.heard(count: heard)
    }
}

@TLAModel
struct BrokenDoorbell {
    @Owned private(set) var bell = DoorbellButton()
    @Linked var chime = DoubleChime()
    private(set) var confirmed = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: DoorbellOut) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }

    @Outputs(of: \Self.$chime)
    private mutating func chimeSaid(_ output: ChimeReply) {
        switch output {
        case .heard(let count): confirmed = count
        }
    }

    @Invariant var oneChimePerRing: Bool { confirmed <= bell.presses }
}

@Outputs enum LeaseReply { case accepted }

@TLAModel(outputs: LeaseReply.self)
struct LeasePeer {
    private(set) var ownsLease = false

    @Action mutating func grant() throws {
        ownsLease = true
        outputs.accepted()
    }
}

@TLAModel
struct SplitLease {
    private(set) var granted = false
    @Linked var left = LeasePeer()
    @Linked var right = LeasePeer()
    private(set) var leftAccepted = false
    private(set) var rightAccepted = false

    @Action mutating func issue() throws {
        try #when(!granted)
        granted = true
        try $left.send(.grant)
        try $right.send(.grant) // Both peers get the same exclusive lease.
    }

    @Outputs(of: \Self.$left)
    private mutating func leftSaid(_ reply: LeaseReply) {
        switch reply {
        case .accepted: leftAccepted = true
        }
    }

    @Outputs(of: \Self.$right)
    private mutating func rightSaid(_ reply: LeaseReply) {
        switch reply {
        case .accepted: rightAccepted = true
        }
    }

    /// The issuer must not receive two acceptances for this single non-revocable lease.
    @Invariant var exclusive: Bool { !leftAccepted || !rightAccepted }
}

@Outputs enum RetryRequest { case ping }
@Outputs enum RetryReply { case pong }

@TLAModel(outputs: RetryRequest.self)
struct RetryingClient {
    @Temporal var finishes: TemporalProperty { .leadsTo(waiting, !waiting) }
    private(set) var waiting = false

    @Action mutating func begin() throws {
        try #when(!waiting)
        waiting = true
        outputs.ping()
    }

    @Action mutating func acknowledge() throws {
        outputs.ping() // Should clear waiting and stop.
    }
}

@TLAModel(outputs: RetryReply.self)
struct ReplyingServer {
    private(set) var received = false

    @Action mutating func reply() throws {
        received = true
        outputs.pong()
    }
}

@TLAModel
struct EndlessRetry {
    @Linked var client = RetryingClient()
    @Linked var server = ReplyingServer()
    private(set) var started = false

    @Action mutating func begin() throws {
        try #when(!started)
        started = true
        try $client.send(.begin)
    }

    @Outputs(of: \Self.$client)
    private mutating func clientSaid(_ output: RetryRequest) throws {
        switch output {
        case .ping: try $server.send(.reply)
        }
    }

    @Outputs(of: \Self.$server)
    private mutating func serverSaid(_ output: RetryReply) throws {
        switch output {
        case .pong: try $client.send(.acknowledge)
        }
    }
}

@TLAModel
struct Entrance {
    @Owned private(set) var door = BrokenDoorbell()

    @Action mutating func press() throws {
        try door.press()
    }
}

@Outputs enum PacketOutput { case packet(value: Int) }

@TLAModel(outputs: PacketOutput.self)
struct PacketSource {
    let value: Int
    private(set) var sent = false

    @Action mutating func sendPacket() throws {
        try #when(!sent)
        sent = true
        outputs.packet(value: value)
    }
}

@TLAModel
struct PacketReceiver {
    @Invariant var empty: Bool { last == 0 }
    private(set) var last = 0

    @Action mutating func record(@In(1...2) value: Int) {
        last = value
    }
}

@TLAModel
struct ConfiguredLink {
    let value: Int
    @Owned private(set) var sender: PacketSource
    @Linked var sink = PacketReceiver()

    init(value: Int) {
        self.value = value
        sender = PacketSource(value: value)
    }

    @Action mutating func sendPacket() throws {
        try sender.sendPacket()
    }

    @Outputs(of: \Self.sender)
    private mutating func senderSaid(_ output: PacketOutput) throws {
        switch output {
        case .packet(let value): try $sink.send(.record(value: value))
        }
    }
}

@TLAModel(outputs: RetryRequest.self)
struct EchoPeer {
    private(set) var started = false

    /// Takes every `begin`: a refused one would fail `NoUnacceptedMessage`.
    @Action mutating func begin() {
        if !started {
            started = true
            outputs.ping()
            outputs.ping()
        }
    }
}

@TLAModel
struct EchoLink {
    @Linked(capacity: 2) var peer = EchoPeer()
    private(set) var echoed = false

    @Action mutating func begin() throws {
        try $peer.send(.begin)
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ output: RetryRequest) {
        switch output {
        case .ping: echoed = true
        }
    }

    @Invariant var noEcho: Bool { !echoed }
}

@TLAModel
struct UnreliableChime {
    @Invariant var once: Bool { heard <= 1 }
    private(set) var heard = 0

    @Action mutating func hear() throws {
        let count = try #oneOf(1...2)
        heard += count
    }
}

@TLAModel
struct UnreliableDoorbell {
    @Owned private(set) var bell = DoorbellButton()
    @Linked var chime = UnreliableChime()

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: DoorbellOut) throws {
        switch output {
        case .ring: try $chime.send(.hear)
        }
    }
}

@TLAModel
struct InterruptedVisit {
    @Linked var visit = FinishingVisit()
    @Owned private(set) var chime = DoubleChime()

    @Outputs(of: \Self.$visit)
    private mutating func visitSaid(_ output: VisitOut) throws {
        switch output {
        case .arrived: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: ChimeReply) {
        switch output {
        case .heard: break
        }
    }

    @Invariant var noVisitors: Bool { pendingDeliveries.isEmpty && chime.heard == 0 }
}

@TLAModel
struct OwnedCascade {
    @Owned private(set) var bell = DoorbellButton()
    @Owned private(set) var chime = DoubleChime()
    private(set) var confirmed = 0

    @Action mutating func press() throws {
        try bell.press()
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: DoorbellOut) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: ChimeReply) {
        switch output {
        case .heard(let count): confirmed = count
        }
    }

    @Invariant var oneConfirmation: Bool { confirmed <= 1 }
}

/// A linked reply still has to reach the parent before it can send.
@TLAModel
struct VisitRelay {
    private(set) var accepted = false
    @Linked var visit = FinishingVisit()
    @Linked var peer = LeasePeer()

    @Outputs(of: \Self.$visit)
    private mutating func visitSaid(_ output: VisitOut) throws {
        switch output {
        case .arrived: try $peer.send(.grant)
        }
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ reply: LeaseReply) {
        switch reply {
        case .accepted: accepted = true
        }
    }

    @Invariant var noLease: Bool { !accepted }
}

@TLAModel
struct LinkedEntrance {
    @Linked var door = BrokenDoorbell()
    private(set) var pressed = false

    @Action mutating func press() throws {
        try #when(!pressed)
        pressed = true
        try $door.send(.press)
    }
}

@Outputs enum BatchReply: Sendable { case echoed(items: [Int]) }

@TLAModel(outputs: BatchReply.self)
struct BatchEcho {
    private(set) var received: [Int] = []

    @Action mutating func echo(@In(Set<[Int]>([[1, 2], [2, 1]])) items: [Int]) {
        received = items
        outputs.echoed(items: items)
    }
}

@TLAModel
struct BatchRoundTrip {
    @Linked var peer = BatchEcho()
    private(set) var sent = false
    private(set) var reply: [Int] = []

    @Action mutating func start() throws {
        try #when(!sent)
        sent = true
        try $peer.send(.echo(items: [2, 1]))
    }

    @Outputs(of: \Self.$peer)
    private mutating func peerSaid(_ output: BatchReply) {
        switch output {
        case .echoed(let items): reply = items
        }
    }

    @Invariant var noReply: Bool { reply == [] }
}

@TLAModel(outputs: DoorbellOut.self)
struct TwoRings {
    private(set) var rang = false

    @Action mutating func press() throws {
        try #when(!rang)
        rang = true
        outputs.ring()
        outputs.ring()
    }
}

@TLAModel
struct TwoRingCascade {
    @Owned private(set) var bell = TwoRings()
    @Owned private(set) var chime = DoubleChime()
    private(set) var confirmed = 0

    @Action mutating func press() throws {
        let accepted = try #oneOf(0...1)
        try bell.press()
        try #when(accepted == 1)
    }

    @Outputs(of: \Self.bell)
    private mutating func bellSaid(_ output: DoorbellOut) throws {
        switch output {
        case .ring: try chime.hear()
        }
    }

    @Outputs(of: \Self.chime)
    private mutating func chimeSaid(_ output: ChimeReply) {
        switch output {
        case .heard(let count): confirmed = count
        }
    }

    @Invariant var atMostTwo: Bool { confirmed <= 2 }
}
