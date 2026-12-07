// Directory-based cache coherence with two concrete nodes, plus an abstract peer representing all other nodes.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/GermanProtocol/GermanCMPWithMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GermanCMPWithMutexModel {
    package enum Node: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case n1, n2, noNode, other
        case ap1 = "n1_OF_NODE", ap2 = "n2_OF_NODE"
        case apNoNode = "noNode_OF_NODE", apOther = "other_OF_NODE"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .n1 }
        package var tlaValue: TLAValue {
            switch self {
            case .n1, .n2, .noNode, .other: .constant(rawValue)
            case .ap1, .ap2, .apNoNode, .apOther: .string(rawValue)
            }
        }
    }

    package enum CacheState: String, CaseIterable, FormalCollectionElement {
        case invalid = "I", shared = "S", exclusive = "E"
    }

    package enum Command: String, CaseIterable, FormalCollectionElement {
        case empty = "Empty", requestShared = "ReqS", requestExclusive = "ReqE"
        case grantShared = "GntS", grantExclusive = "GntE", invalidate = "Inv", acknowledge = "InvAck"
    }

    package struct Configuration {
        @TLADomain(NonEmptySubsets(of: Set<Node>([.n1, .n2, .ap1, .ap2]).assuming(FormalSet<Node>.self)))
        package let nodes: FormalSet<Node>
        @TLADomain(Set<Node>([.noNode, .apNoNode]))
        package let noNode: Node
        @TLADomain(Set<Node>([.other, .apOther]))
        package let other: Node
    }

    package struct State {
        package var cache: FormalDictionary<Node, CacheState>
        @TLAName("chan1") package var requestChannel: FormalDictionary<Node, Command>
        @TLAName("chan2") package var responseChannel: FormalDictionary<Node, Command>
        @TLAName("chan3") package var acknowledgementChannel: FormalDictionary<Node, Command>
        @TLAName("invSet") package var awaitingInvalidation: FormalSet<Node>
        @TLAName("shrSet") package var sharers: FormalSet<Node>
        @TLAName("exGntd") package var exclusiveGranted: Bool = false
        @TLAName("curCmd") package var currentCommand: Command = Command.empty
        @TLAName("curPtr") package var requester: Node
    }

    package enum Action: Hashable, Sendable {
        @TLAName("SendReq") case sendRequest(node: Node)
        @TLAName("RecvReq") case receiveRequest(node: Node)
        @TLAName("SendInv") case sendInvalidation(node: Node)
        @TLAName("SendInvAck") case acknowledgeInvalidation(node: Node)
        @TLAName("RecvInvAck") case receiveAcknowledgement(node: Node)
        @TLAName("SendGnt") case sendGrant(node: Node)
        @TLAName("RecvGnt") case receiveGrant(node: Node)
        @TLAName("ABS_RecvReq") case receiveAbstractRequest
        @TLAName("ABS_SendGnt") case grantAbstractRequest
        @TLAName("ABS_RecvInvAck") case receiveAbstractAcknowledgement
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "GermanCMPWithMutex") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let noNode = config.noNode
            let other = config.other
            Assume(!nodes.contains(noNode))
            Assume(!nodes.contains(other) && other != noNode)
            let requests = SetExpr<Command>.literal(.requestShared, .requestExclusive)
            let grants = SetExpr<Command>.literal(.grantShared, .grantExclusive)
            let emptyChannel = FormalDictionary<Node, Command>.mapping(over: nodes) { _ in Command.empty }
            let state = State.initially(in: scope,
                cache: .value(FormalDictionary<Node, CacheState>.mapping(over: nodes) { _ in CacheState.invalid }),
                requestChannel: .value(emptyChannel), responseChannel: .value(emptyChannel),
                acknowledgementChannel: .value(emptyChannel), awaitingInvalidation: .value(FormalSet<Node>()),
                sharers: .value(FormalSet<Node>()), requester: .value(noNode))

            Do(Action.Label.sendRequest, over: nodes) { node in
                Guard(state.requestChannel[node] == Command.empty)
                With(requests) { c in
                    Guard(state.cache[node] == CacheState.invalid || (c == Command.requestExclusive && state.cache[node] == CacheState.shared))
                    state.requestChannel[node].set(c)
                }
            }
            Do(Action.Label.receiveRequest, over: nodes) { node in
                Guard(state.currentCommand == Command.empty && requests.contains(state.requestChannel[node]))
                state.currentCommand.set(state.requestChannel[node])
                state.requester.set(node)
                state.requestChannel[node].set(Command.empty)
                state.awaitingInvalidation.set(state.sharers)
            }
            Do(Action.Label.sendInvalidation, over: nodes) { node in
                Guard(state.responseChannel[node] == Command.empty && state.awaitingInvalidation.contains(node))
                Guard(state.currentCommand == Command.requestExclusive || (state.currentCommand == Command.requestShared && state.exclusiveGranted))
                state.responseChannel[node].set(Command.invalidate)
                state.awaitingInvalidation.remove(node)
            }
            Do(Action.Label.acknowledgeInvalidation, over: nodes) { node in
                Guard(state.responseChannel[node] == Command.invalidate && state.acknowledgementChannel[node] == Command.empty)
                state.responseChannel[node].set(Command.empty)
                state.acknowledgementChannel[node].set(Command.acknowledge)
                state.cache[node].set(CacheState.invalid)
            }
            Do(Action.Label.receiveAcknowledgement, over: nodes) { node in
                Guard(state.acknowledgementChannel[node] == Command.acknowledge && state.currentCommand != Command.empty)
                state.acknowledgementChannel[node].set(Command.empty)
                state.sharers.remove(node)
                state.exclusiveGranted.set(false)
            }
            Do(Action.Label.sendGrant, over: nodes) { node in
                Guard(requests.contains(state.currentCommand) && state.requester == node && state.responseChannel[node] == Command.empty)
                Guard(!state.exclusiveGranted && (state.currentCommand != Command.requestExclusive || state.sharers.isEmpty))
                state.responseChannel[node].set(If(state.currentCommand == Command.requestShared, then: Command.grantShared, else: Command.grantExclusive))
                state.sharers.insert(node)
                state.exclusiveGranted.set(state.currentCommand == Command.requestExclusive)
                state.currentCommand.set(Command.empty)
                state.requester.set(noNode)
            }
            Do(Action.Label.receiveGrant, over: nodes) { node in
                Guard(grants.contains(state.responseChannel[node]))
                state.cache[node].set(If(state.responseChannel[node] == Command.grantShared, then: CacheState.shared, else: CacheState.exclusive))
                state.responseChannel[node].set(Command.empty)
            }

            Do(Action.Label.receiveAbstractRequest) {
                Guard(state.currentCommand == Command.empty)
                With(requests) { c in state.currentCommand.set(c) }
                state.requester.set(other)
                state.awaitingInvalidation.set(state.sharers)
            }
            Do(Action.Label.grantAbstractRequest) {
                Guard(requests.contains(state.currentCommand) && state.requester == other && !state.exclusiveGranted)
                Guard(state.currentCommand != Command.requestExclusive || state.sharers.isEmpty)
                state.exclusiveGranted.set(state.currentCommand == Command.requestExclusive)
                state.currentCommand.set(Command.empty)
                state.requester.set(noNode)
            }
            Do(Action.Label.receiveAbstractAcknowledgement) {
                Guard(state.currentCommand != Command.empty && state.exclusiveGranted)
                Guard(nodes.allSatisfy { peer in state.cache[peer] != CacheState.exclusive && state.responseChannel[peer] != Command.grantExclusive && state.acknowledgementChannel[peer] != Command.acknowledge })
                state.exclusiveGranted.set(false)
            }

            Invariant("TypeOK") {
                Functions(from: nodes, to: SetExpr<CacheState>.literal(.invalid, .shared, .exclusive)).contains(state.cache)
                Functions(from: nodes, to: SetExpr<Command>.literal(.empty, .requestShared, .requestExclusive)).contains(state.requestChannel)
                Functions(from: nodes, to: SetExpr<Command>.literal(.empty, .invalidate, .grantShared, .grantExclusive)).contains(state.responseChannel)
                Functions(from: nodes, to: SetExpr<Command>.literal(.empty, .acknowledge)).contains(state.acknowledgementChannel)
                state.awaitingInvalidation.isSubset(of: nodes) && state.sharers.isSubset(of: nodes)
                Set<Bool>([false, true]).contains(state.exclusiveGranted)
                SetExpr<Command>.literal(.empty, .requestShared, .requestExclusive).contains(state.currentCommand)
                nodes.contains(state.requester) || state.requester == noNode || state.requester == other
            }
            Invariant("Coherence") {
                nodes.allSatisfy { node in nodes.allSatisfy { peer in
                    node == peer || ((state.cache[node] != CacheState.exclusive || state.cache[peer] == CacheState.invalid) &&
                            (state.cache[node] != CacheState.shared || state.cache[peer] == CacheState.invalid || state.cache[peer] == CacheState.shared))
                } }
            }
            Invariant("Lemma_1") {
                nodes.allSatisfy { node in
                    state.acknowledgementChannel[node] != Command.acknowledge || state.currentCommand == Command.empty || !state.exclusiveGranted ||
                        nodes.allSatisfy { peer in node == peer || (state.cache[peer] != CacheState.exclusive && state.responseChannel[peer] != Command.grantExclusive && state.acknowledgementChannel[peer] != Command.acknowledge) }
                }
            }
            let nodeSymmetry = Symmetry(nodes)
            nodeSymmetry
        }
    }
}

package enum GermanCMPWithMutexChecks {
    package typealias Run = GermanCMPWithMutexModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                configuration: .init(nodes: [.ap1, .ap2], noNode: .apNoNode, other: .apOther),
                checking: [.TypeOK, .Coherence, .Lemma_1])
        }
    }

    package static var mcGermanCMPWithMutex: Run {
        get throws {
            try .run("MCGermanCMPWithMutex",
                configuration: .init(nodes: [.n1, .n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Lemma_1],
                symmetry: .nodeSymmetry)
        }
    }

    package static var singleNode: Run {
        get throws {
            try .run("SingleNode",
                configuration: .init(nodes: [.n2], noNode: .noNode, other: .other),
                checking: [.TypeOK, .Coherence, .Lemma_1], symmetry: .nodeSymmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, mcGermanCMPWithMutex, singleNode] } }
}
