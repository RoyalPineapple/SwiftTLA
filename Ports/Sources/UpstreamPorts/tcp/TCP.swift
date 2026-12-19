// TCP connection establishment, close, and reset between two peers with independent message queues.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/tcp/tcp.tla
import SwiftTLA
import SwiftTLAMacros

@TLAName("MCtcp") @TLAModel
package struct TCPModel {
    package enum Peer: CaseIterable {
        @TLAName("A") case a
        @TLAName("B") case b
        @TLAName("Client") case client
        @TLAName("Server") case server
    }

    package enum Phase: String, CaseIterable {
        case listening = "LISTEN"
        case closed = "CLOSED"
        case synSent = "SYN-SENT"
        case synReceived = "SYN-RECEIVED"
        case established = "ESTABLISHED"
        case finWait1 = "FIN-WAIT-1"
        case finWait2 = "FIN-WAIT-2"
        case closing = "CLOSING"
        case closeWait = "CLOSE-WAIT"
        case lastAck = "LAST-ACK"
        case timeWait = "TIME-WAIT"
        package static var defaultValue: Self { .closed }
    }

    package enum Segment: String, CaseIterable {
        case syn = "SYN"
        case synAck = "SYN,ACK"
        case ack = "ACK"
        case reset = "RST"
        case fin = "FIN"
        case ackOfFin = "ACKofFIN"
    }

    @TLAName("Peers") package let peers: Set<Peer>
    @TLAName("tcb") private(set) package var hasControlBlock: [Peer: Bool]
    @TLAName("connstate") private(set) package var phase: [Peer: Phase]
    @TLAName("network") private(set) package var inbox: [Peer: [Segment]]

    init(peers: Set<Peer>) {
        self.peers = peers
        hasControlBlock = Dictionary(uniqueKeysWithValues: peers.map { peer in (peer, true) })
        phase = #anyOf(Set(peers.map { initiator in
            Dictionary(uniqueKeysWithValues: peers.map { peer in
                (peer, peer == initiator ? Phase.synSent : Phase.listening)
            })
        }))
        inbox = Self.initialInbox(peers, phases: phase)
    }

    private static func initialInbox(_ peers: Set<Peer>, phases: [Peer: Phase]) -> [Peer: [Segment]] {
        Dictionary(uniqueKeysWithValues: peers.map { peer in
            (peer, phases[peer]! == Phase.synSent ? [Segment]() : [Segment.syn])
        })
    }

    @Assumption var twoPeers: Bool { peers.count == 2 }

    @TLAName("PASSIVE_OPEN") @Action
    mutating func passiveOpen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .closed)
        phase[local] = .listening
        hasControlBlock[local] = true
    }

    @TLAName("ACTIVE_OPEN") @Action
    mutating func activeOpen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .closed)
        inbox[remote]!.append(.syn)
        phase[local] = .synSent
        hasControlBlock[local] = true
    }

    @Fair @TLAName("CLOSE_SYN_SENT") @Action
    mutating func closeSynSent(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .synSent)
        phase[local] = .closed
        hasControlBlock[local] = false
    }

    @TLAName("CLOSE_SYN_RECEIVED") @Action
    mutating func closeSynReceived(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .synReceived)
        inbox[remote]!.append(.fin)
        phase[local] = .finWait1
    }

    @TLAName("SEND") @Action
    mutating func send(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .listening)
        inbox[remote]!.append(.syn)
        phase[local] = .synSent
    }

    @TLAName("CLOSE_LISTEN") @Action
    mutating func closeListen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .listening)
        phase[local] = .closed
        hasControlBlock[local] = false
    }

    @TLAName("CLOSE_ESTABLISHED") @Action
    mutating func closeEstablished(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .established)
        inbox[remote]!.append(.fin)
        phase[local] = .finWait1
    }

    @TLAName("CLOSE_CLOSE_WAIT") @Action
    mutating func closeCloseWait(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .closeWait)
        inbox[remote]!.append(.fin)
        phase[local] = .lastAck
    }

    @TLAName("SynSent") @Action
    mutating func synSent(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .synSent && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == .syn {
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(.synAck)
            phase[local] = .synReceived
        } else {
            try #when(segment == .synAck)
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(.ack)
            phase[local] = .established
        }
    }

    @TLAName("SynReceived") @Action
    mutating func synReceived(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .synReceived && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == .reset {
            inbox[local]!.remove(at: 0)
            phase[local] = .listening
        } else {
            try #when(segment == .ack)
            inbox[local]!.remove(at: 0)
            phase[local] = .established
        }
    }

    @TLAName("Listen") @Action
    mutating func listen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .listening && !inbox[local]!.isEmpty)
        try #when(inbox[local]![0] == .syn)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(.synAck)
        phase[local] = .synReceived
    }

    @TLAName("Established") @Action
    mutating func established(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .established && !inbox[local]!.isEmpty)
        try #when(inbox[local]![0] == .fin)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(.ackOfFin)
        phase[local] = .closeWait
    }

    @TLAName("FinWait1") @Action
    mutating func finWait1(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .finWait1 && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == .fin {
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(.ackOfFin)
            phase[local] = .closing
        } else {
            try #when(segment == .ackOfFin)
            inbox[local]!.remove(at: 0)
            phase[local] = .finWait2
        }
    }

    @TLAName("FinWait2") @Action
    mutating func finWait2(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .finWait2 && !inbox[local]!.isEmpty)
        try #when(inbox[local]![0] == .fin)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(.ackOfFin)
        phase[local] = .timeWait
    }

    @TLAName("Closing") @Action
    mutating func closing(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .closing && !inbox[local]!.isEmpty)
        try #when(inbox[local]![0] == .ackOfFin)
        inbox[local]!.remove(at: 0)
        phase[local] = .timeWait
    }

    @TLAName("LastAck") @Action
    mutating func lastAck(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .lastAck && !inbox[local]!.isEmpty)
        try #when(inbox[local]![0] == .ackOfFin)
        inbox[local]!.remove(at: 0)
        phase[local] = .closed
    }

    @TLAName("TimeWait") @Action
    mutating func timeWait(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .timeWait && hasControlBlock[local]!)
        phase[local] = .closed
        hasControlBlock[local] = false
    }

    @TLAName("Note2") @Action
    mutating func note2(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote && phase[local]! == .finWait1)
        try #when(inbox[local]!.count >= 2 && inbox[local]![0] == .fin && inbox[local]![1] == .ackOfFin)
        inbox[local]!.remove(at: 0)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(.ackOfFin)
        phase[local] = .timeWait
    }

    @TLAName("Note3") @Action
    mutating func note3(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try #when(local != remote)
        // Both alternatives may be enabled for the same pair.
        if try #oneOf([false, true]) {
            try #when(!inbox[local]!.isEmpty && inbox[local]![0] == .reset)
            inbox[local]!.remove(at: 0)
            let phaseAfterReset = try #oneOf([Phase.listening, Phase.closed])
            phase[local] = phaseAfterReset
        } else {
            try #when(hasControlBlock[local]!)
            inbox[remote]!.append(.reset)
            phase[local] = .timeWait
        }
    }

    @Fairness var networkProgress: FairnessRule<Action> {
        .weak(anyOf: [.synSent, .synReceived, .listen, .established, .finWait1,
            .finWait2, .closing, .lastAck, .timeWait, .note2])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        // Bool, Phase and [Segment] values need no test: the Swift types hold only those. The keys are tested.
        Set(hasControlBlock.keys) == peers && Set(phase.keys) == peers && Set(inbox.keys) == peers
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        peers.allSatisfy { peer in peers.allSatisfy { other in
            !inbox[peer]!.isEmpty || !inbox[other]!.isEmpty
                || ((phase[peer]! == .established) == (phase[other]! == .established))
        } }
    }

    @TLAName("Prop") @Temporal func progress(@In(\Self.peers) peer: Peer) -> TemporalProperty {
        .leadsTo(phase[peer]! == .synSent, Set<Phase>([.established, .listening, .closed]).contains(phase[peer]!))
    }

    @Constraint var noAdjacentDuplicates: Bool {
        peers.allSatisfy { peer in
            let messages = inbox[peer]!
            return messages.count < 2 || (1..<messages.count).allSatisfy { i in messages[i - 1] != messages[i] }
        }
    }

    // SingleActiveOpen excludes any edge satisfying OPEN or SEND, even when another action produced it.
    @ActionConstraint func singleActiveOpen(next: Self) -> Bool {
        !peers.contains { local in peers.contains { remote in
            let remoteUnchanged = next.phase[remote]! == phase[remote]!
                && next.hasControlBlock[remote]! == hasControlBlock[remote]!
            let opens = phase[local]! == .closed && next.hasControlBlock[local]!
            let passive = opens && next.phase[local]! == .listening && next.inbox[remote]! == inbox[remote]!
            let sends = phase[local]! == .listening && next.hasControlBlock[local]! == hasControlBlock[local]!
            let active = (opens || sends) && next.phase[local]! == .synSent
                && next.inbox[remote]! == inbox[remote]! + [Segment.syn]
            return local != remote && remoteUnchanged && next.inbox[local]! == inbox[local]! && (passive || active)
        } }
    }
}

package enum TCPChecks {
    package typealias Run = TCPModel.Machine.ValidationScenario

    private static func check(_ name: String, peers: Set<TCPModel.Peer>) -> Run {
        .run(name, configuration: .init(peers: peers), checking: [.TypeOK, .Inv, .Prop])
    }

    package static let upstream = check("Upstream", peers: [.a, .b])
    package static let clientServer = check("ClientServer", peers: [.client, .server])
}
