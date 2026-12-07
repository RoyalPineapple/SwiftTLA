// TCP connection establishment, close, and reset between two peers with independent message queues.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/tcp/tcp.tla
import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum TCPModel {
    package enum Peer: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case a = "A", b = "B", client = "Client", server = "Server"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .a }
        package var tlaValue: TLAValue { .constant(rawValue) }
    }

    package enum Phase: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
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
        package static let finiteValues = allCases
        package static var defaultValue: Self { .closed }
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package enum Segment: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case syn = "SYN"
        case synAck = "SYN,ACK"
        case ack = "ACK"
        case reset = "RST"
        case fin = "FIN"
        case ackOfFin = "ACKofFIN"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .syn }
        package var tlaValue: TLAValue { .string(rawValue) }
    }

    package struct Configuration {
        @TLAName("Peers") package let peers: FormalSet<Peer>
    }

    package struct State {
        @TLAName("tcb") package var hasControlBlock: FormalDictionary<Peer, Bool>
        @TLAName("connstate") package var phase: FormalDictionary<Peer, Phase>
        @TLAName("network") package var inbox: FormalDictionary<Peer, [Segment]>
    }

    package enum Action: Hashable, Sendable {
        @TLAName("PASSIVE_OPEN") case passiveOpen(local: Peer, remote: Peer)
        @TLAName("ACTIVE_OPEN") case activeOpen(local: Peer, remote: Peer)
        @TLAName("SEND") case send(local: Peer, remote: Peer)
        @TLAName("CLOSE_SYN_SENT") case closeSynSent(local: Peer, remote: Peer)
        @TLAName("CLOSE_SYN_RECEIVED") case closeSynReceived(local: Peer, remote: Peer)
        @TLAName("CLOSE_LISTEN") case closeListen(local: Peer, remote: Peer)
        @TLAName("CLOSE_ESTABLISHED") case closeEstablished(local: Peer, remote: Peer)
        @TLAName("CLOSE_CLOSE_WAIT") case closeCloseWait(local: Peer, remote: Peer)
        @TLAName("SynSent") case synSent(local: Peer, remote: Peer)
        @TLAName("SynReceived") case synReceived(local: Peer, remote: Peer)
        @TLAName("Listen") case listen(local: Peer, remote: Peer)
        @TLAName("Established") case established(local: Peer, remote: Peer)
        @TLAName("FinWait1") case finWait1(local: Peer, remote: Peer)
        @TLAName("FinWait2") case finWait2(local: Peer, remote: Peer)
        @TLAName("Closing") case closing(local: Peer, remote: Peer)
        @TLAName("LastAck") case lastAck(local: Peer, remote: Peer)
        @TLAName("TimeWait") case timeWait(local: Peer, remote: Peer)
        @TLAName("Note2") case note2(local: Peer, remote: Peer)
        @TLAName("Note3") case note3(local: Peer, remote: Peer)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "MCtcp") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .sequences)
            let peers = config.peers
            Assume(peers.count == 2)
            let initialPhases = peers.mapping { initiator in
                FormalDictionary<Peer, Phase>.mapping(over: peers) { peer in
                    If(peer == initiator, then: Phase.synSent, else: Phase.listening)
                }
            }
            let state = State.initially(in: scope,
                hasControlBlock: .value(FormalDictionary<Peer, Bool>.mapping(over: peers) { _ in true }),
                phase: .oneOf(initialPhases),
                inbox: .value(FormalDictionary<Peer, [Segment]>.mapping(over: peers) { peer in
                    If(State.initial(\.phase)[peer] == Phase.synSent, then: [Segment](), else: [Segment.syn])
                }))

            Do(Action.Label.passiveOpen, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.closed)
                state.phase[local].set(Phase.listening)
                state.hasControlBlock[local].set(true)
            }

            Do(Action.Label.activeOpen, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.closed)
                state.inbox[remote].append(Segment.syn)
                state.phase[local].set(Phase.synSent)
                state.hasControlBlock[local].set(true)
            }

            let closeSynSent = Do(Action.Label.closeSynSent, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.synSent)
                state.phase[local].set(Phase.closed)
                state.hasControlBlock[local].set(false)
            }

            Do(Action.Label.closeSynReceived, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.synReceived)
                state.inbox[remote].append(Segment.fin)
                state.phase[local].set(Phase.finWait1)
            }

            Do(Action.Label.send, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.listening)
                state.inbox[remote].append(Segment.syn)
                state.phase[local].set(Phase.synSent)
            }

            Do(Action.Label.closeListen, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.listening)
                state.phase[local].set(Phase.closed)
                state.hasControlBlock[local].set(false)
            }

            Do(Action.Label.closeEstablished, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.established)
                state.inbox[remote].append(Segment.fin)
                state.phase[local].set(Phase.finWait1)
            }

            Do(Action.Label.closeCloseWait, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.closeWait)
                state.inbox[remote].append(Segment.fin)
                state.phase[local].set(Phase.lastAck)
            }

            let synSent = Do(Action.Label.synSent, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.synSent && !state.inbox[local].isEmpty)
                Either {
                    Guard(state.inbox[local].head() == Segment.syn)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.inbox[remote].append(Segment.synAck)
                    state.phase[local].set(Phase.synReceived)
                } or: {
                    Guard(state.inbox[local].head() == Segment.synAck)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.inbox[remote].append(Segment.ack)
                    state.phase[local].set(Phase.established)
                }
            }

            let synReceived = Do(Action.Label.synReceived, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.synReceived && !state.inbox[local].isEmpty)
                Either {
                    Guard(state.inbox[local].head() == Segment.reset)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.phase[local].set(Phase.listening)
                } or: {
                    Guard(state.inbox[local].head() == Segment.ack)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.phase[local].set(Phase.established)
                }
            }

            let listen = Do(Action.Label.listen, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.listening && !state.inbox[local].isEmpty)
                Guard(state.inbox[local].head() == Segment.syn)
                state.inbox[local].set(state.inbox[local].tail())
                state.inbox[remote].append(Segment.synAck)
                state.phase[local].set(Phase.synReceived)
            }

            let established = Do(Action.Label.established, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.established && !state.inbox[local].isEmpty)
                Guard(state.inbox[local].head() == Segment.fin)
                state.inbox[local].set(state.inbox[local].tail())
                state.inbox[remote].append(Segment.ackOfFin)
                state.phase[local].set(Phase.closeWait)
            }

            let finWait1 = Do(Action.Label.finWait1, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.finWait1 && !state.inbox[local].isEmpty)
                Either {
                    Guard(state.inbox[local].head() == Segment.fin)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.inbox[remote].append(Segment.ackOfFin)
                    state.phase[local].set(Phase.closing)
                } or: {
                    Guard(state.inbox[local].head() == Segment.ackOfFin)
                    state.inbox[local].set(state.inbox[local].tail())
                    state.phase[local].set(Phase.finWait2)
                }
            }

            let finWait2 = Do(Action.Label.finWait2, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.finWait2 && !state.inbox[local].isEmpty)
                Guard(state.inbox[local].head() == Segment.fin)
                state.inbox[local].set(state.inbox[local].tail())
                state.inbox[remote].append(Segment.ackOfFin)
                state.phase[local].set(Phase.timeWait)
            }

            let closing = Do(Action.Label.closing, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.closing && !state.inbox[local].isEmpty)
                Guard(state.inbox[local].head() == Segment.ackOfFin)
                state.inbox[local].set(state.inbox[local].tail())
                state.phase[local].set(Phase.timeWait)
            }

            let lastAck = Do(Action.Label.lastAck, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.lastAck && !state.inbox[local].isEmpty)
                Guard(state.inbox[local].head() == Segment.ackOfFin)
                state.inbox[local].set(state.inbox[local].tail())
                state.phase[local].set(Phase.closed)
            }

            let timeWait = Do(Action.Label.timeWait, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.timeWait && state.hasControlBlock[local])
                state.phase[local].set(Phase.closed)
                state.hasControlBlock[local].set(false)
            }
            let note2 = Do(Action.Label.note2, over: peers, peers) { local, remote in
                Guard(local != remote && state.phase[local] == Phase.finWait1)
                Guard(state.inbox[local].count >= 2 && state.inbox[local][1] == Segment.fin && state.inbox[local][2] == Segment.ackOfFin)
                state.inbox[local].set(state.inbox[local].tail().tail())
                state.inbox[remote].append(Segment.ackOfFin)
                state.phase[local].set(Phase.timeWait)
            }
            Do(Action.Label.note3, over: peers, peers) { local, remote in
                Guard(local != remote)
                Either {
                    Guard(state.hasControlBlock[local])
                    state.inbox[remote].append(Segment.reset)
                    state.phase[local].set(Phase.timeWait)
                } or: {
                    Guard(!state.inbox[local].isEmpty && state.inbox[local].head() == Segment.reset)
                    state.inbox[local].set(state.inbox[local].tail())
                    With(Set<Phase>([Phase.listening, Phase.closed])) { next in state.phase[local].set(next) }
                }
            }
            WeakFairness(anyOf: [synSent, synReceived, listen, established, finWait1, finWait2, closing, lastAck, timeWait, note2])
            WeakFairness(closeSynSent)

            Invariant("TypeOK") {
                Functions(from: peers, to: Bool.all).contains(state.hasControlBlock)
                    && Functions(from: peers, to: Phase.all).contains(state.phase)
                    && state.inbox.keys == peers && peers.allSatisfy { p in Sequences(of: Segment.all).contains(state.inbox[p]) }
            }
            Invariant("Inv") {
                peers.allSatisfy { p in peers.allSatisfy { q in
                    !state.inbox[p].isEmpty || !state.inbox[q].isEmpty || ((state.phase[p] == Phase.established) == (state.phase[q] == Phase.established))
                } }
            }
            Temporal("Prop", forEach: peers) { p in
                .leadsTo(state.phase[p] == Phase.synSent, Set<Phase>([Phase.established, Phase.listening, Phase.closed]).contains(state.phase[p]))
            }
            Constraint(peers.allSatisfy { p in
                IntRange(1, through: state.inbox[p].count - 1).allSatisfy { i in state.inbox[p][i] != state.inbox[p][i + 1] }
            })
            // SingleActiveOpen excludes any edge satisfying OPEN or SEND, even when another action produced it.
            ActionConstraint(on: Triple.literal(state.hasControlBlock, state.phase, state.inbox)) { before, after in
                !peers.contains { local in peers.contains { remote in
                    let remoteUnchanged = after.second()[remote] == before.second()[remote] && after.first()[remote] == before.first()[remote]
                    let opens = before.second()[local] == Phase.closed && after.first()[local]
                    let passive = opens && after.second()[local] == Phase.listening && after.third()[remote] == before.third()[remote]
                    let sends = before.second()[local] == Phase.listening && after.first()[local] == before.first()[local]
                    let active = (opens || sends) && after.second()[local] == Phase.synSent
                        && after.third()[remote] == before.third()[remote].appending(Segment.syn)
                    return local != remote && remoteUnchanged && after.third()[local] == before.third()[local] && (passive || active)
                } }
            }
        }
    }
}

package enum TCPChecks {
    package typealias Run = TCPModel.Machine.ValidationScenario

    private static func check(_ name: String, peers: FormalSet<TCPModel.Peer>) throws -> Run {
        try .run(name, configuration: .init(peers: peers), checking: [.TypeOK, .Inv, .Prop])
    }

    package static var upstream: Run { get throws { try check("Upstream", peers: [.a, .b]) } }
    package static var clientServer: Run { get throws { try check("ClientServer", peers: [.client, .server]) } }
}
