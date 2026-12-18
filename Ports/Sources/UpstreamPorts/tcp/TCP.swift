// TCP connection establishment, close, and reset between two peers with independent message queues.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/tcp/tcp.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCtcp")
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
        phase = anyOf(Set(peers.map { initiator in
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
        try require(local != remote && phase[local]! == Phase.closed)
        phase[local] = Phase.listening
        hasControlBlock[local] = true
    }

    @TLAName("ACTIVE_OPEN") @Action
    mutating func activeOpen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.closed)
        inbox[remote]!.append(Segment.syn)
        phase[local] = Phase.synSent
        hasControlBlock[local] = true
    }

    @Fair @TLAName("CLOSE_SYN_SENT") @Action
    mutating func closeSynSent(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.synSent)
        phase[local] = Phase.closed
        hasControlBlock[local] = false
    }

    @TLAName("CLOSE_SYN_RECEIVED") @Action
    mutating func closeSynReceived(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.synReceived)
        inbox[remote]!.append(Segment.fin)
        phase[local] = Phase.finWait1
    }

    @TLAName("SEND") @Action
    mutating func send(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.listening)
        inbox[remote]!.append(Segment.syn)
        phase[local] = Phase.synSent
    }

    @TLAName("CLOSE_LISTEN") @Action
    mutating func closeListen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.listening)
        phase[local] = Phase.closed
        hasControlBlock[local] = false
    }

    @TLAName("CLOSE_ESTABLISHED") @Action
    mutating func closeEstablished(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.established)
        inbox[remote]!.append(Segment.fin)
        phase[local] = Phase.finWait1
    }

    @TLAName("CLOSE_CLOSE_WAIT") @Action
    mutating func closeCloseWait(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.closeWait)
        inbox[remote]!.append(Segment.fin)
        phase[local] = Phase.lastAck
    }

    @TLAName("SynSent") @Action
    mutating func synSent(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.synSent && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == Segment.syn {
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(Segment.synAck)
            phase[local] = Phase.synReceived
        } else {
            try require(segment == Segment.synAck)
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(Segment.ack)
            phase[local] = Phase.established
        }
    }

    @TLAName("SynReceived") @Action
    mutating func synReceived(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.synReceived && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == Segment.reset {
            inbox[local]!.remove(at: 0)
            phase[local] = Phase.listening
        } else {
            try require(segment == Segment.ack)
            inbox[local]!.remove(at: 0)
            phase[local] = Phase.established
        }
    }

    @TLAName("Listen") @Action
    mutating func listen(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.listening && !inbox[local]!.isEmpty)
        try require(inbox[local]![0] == Segment.syn)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(Segment.synAck)
        phase[local] = Phase.synReceived
    }

    @TLAName("Established") @Action
    mutating func established(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.established && !inbox[local]!.isEmpty)
        try require(inbox[local]![0] == Segment.fin)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(Segment.ackOfFin)
        phase[local] = Phase.closeWait
    }

    @TLAName("FinWait1") @Action
    mutating func finWait1(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.finWait1 && !inbox[local]!.isEmpty)
        let segment = inbox[local]![0]
        if segment == Segment.fin {
            inbox[local]!.remove(at: 0)
            inbox[remote]!.append(Segment.ackOfFin)
            phase[local] = Phase.closing
        } else {
            try require(segment == Segment.ackOfFin)
            inbox[local]!.remove(at: 0)
            phase[local] = Phase.finWait2
        }
    }

    @TLAName("FinWait2") @Action
    mutating func finWait2(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.finWait2 && !inbox[local]!.isEmpty)
        try require(inbox[local]![0] == Segment.fin)
        inbox[local]!.remove(at: 0)
        inbox[remote]!.append(Segment.ackOfFin)
        phase[local] = Phase.timeWait
    }

    @TLAName("Closing") @Action
    mutating func closing(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.closing && !inbox[local]!.isEmpty)
        try require(inbox[local]![0] == Segment.ackOfFin)
        inbox[local]!.remove(at: 0)
        phase[local] = Phase.timeWait
    }

    @TLAName("LastAck") @Action
    mutating func lastAck(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.lastAck && !inbox[local]!.isEmpty)
        try require(inbox[local]![0] == Segment.ackOfFin)
        inbox[local]!.remove(at: 0)
        phase[local] = Phase.closed
    }

    @TLAName("TimeWait") @Action
    mutating func timeWait(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.timeWait && hasControlBlock[local]!)
        phase[local] = Phase.closed
        hasControlBlock[local] = false
    }

    @TLAName("Note2") @Action
    mutating func note2(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote && phase[local]! == Phase.finWait1)
        try require(inbox[local]!.count >= 2 && inbox[local]![0] == Segment.fin && inbox[local]![1] == Segment.ackOfFin)
        inbox[local] = Array(Array(inbox[local]!.dropFirst()).dropFirst())
        inbox[remote]!.append(Segment.ackOfFin)
        phase[local] = Phase.timeWait
    }

    @TLAName("Note3") @Action
    mutating func note3(@In(\Self.peers) local: Peer, @In(\Self.peers) remote: Peer) throws {
        try require(local != remote)
        // Both alternatives may be enabled for the same pair.
        if try oneOf([false, true]) {
            try require(!inbox[local]!.isEmpty && inbox[local]![0] == Segment.reset)
            inbox[local]!.remove(at: 0)
            let phaseAfterReset = try oneOf([Phase.listening, Phase.closed])
            phase[local] = phaseAfterReset
        } else {
            try require(hasControlBlock[local]!)
            inbox[remote]!.append(Segment.reset)
            phase[local] = Phase.timeWait
        }
    }

    @Fairness var networkProgress: FairnessRule<Action> {
        .weak(anyOf: [.synSent, .synReceived, .listen, .established, .finWait1,
            .finWait2, .closing, .lastAck, .timeWait, .note2])
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Dictionary.all(from: peers, to: [true, false]).contains(hasControlBlock)
            && Dictionary.all(from: peers, to: Phase.allCases).contains(phase)
            && Set(inbox.keys) == peers
            && peers.allSatisfy { peer in Array<Segment>.all(of: Segment.allCases).contains(inbox[peer]!) }
    }

    @TLAName("Inv") @Invariant var invariant: Bool {
        peers.allSatisfy { peer in peers.allSatisfy { other in
            !inbox[peer]!.isEmpty || !inbox[other]!.isEmpty
                || ((phase[peer]! == Phase.established) == (phase[other]! == Phase.established))
        } }
    }

    @TLAName("Prop") @Temporal func progress(@In(\Self.peers) peer: Peer) -> TemporalProperty {
        .leadsTo(phase[peer]! == Phase.synSent, Set([Phase.established, Phase.listening, Phase.closed]).contains(phase[peer]!))
    }

    @Constraint var noAdjacentDuplicates: Bool {
        peers.allSatisfy { peer in
            let messages = inbox[peer]!
            return messages.count < 2 || (1..<messages.count).allSatisfy { i in messages[i - 1] != messages[i] }
        }
    }

    typealias Connection = Triple<[Peer: Bool], [Peer: Phase], [Peer: [Segment]]>
    var connection: Connection { Triple(first: hasControlBlock, second: phase, third: inbox) }

    // SingleActiveOpen excludes any edge satisfying OPEN or SEND, even when another action produced it.
    @ActionConstraint(on: \Self.connection)
    func singleActiveOpen(_ before: Connection, _ after: Connection) -> Bool {
        !peers.contains { local in peers.contains { remote in
            let remoteUnchanged = after.second[remote]! == before.second[remote]!
                && after.first[remote]! == before.first[remote]!
            let opens = before.second[local]! == Phase.closed && after.first[local]!
            let passive = opens && after.second[local]! == Phase.listening && after.third[remote]! == before.third[remote]!
            let sends = before.second[local]! == Phase.listening && after.first[local]! == before.first[local]!
            let active = (opens || sends) && after.second[local]! == Phase.synSent
                && after.third[remote]! == before.third[remote]! + [Segment.syn]
            return local != remote && remoteUnchanged && after.third[local]! == before.third[local]! && (passive || active)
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
