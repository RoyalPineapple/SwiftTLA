// Two caches exchange grants, invalidations and data. A writeback from the exclusive holder updates memory.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/GermanProtocol/GermanData.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum APGermanDataModel {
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

    package enum Payload: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case d1, d2, noData
        case ap1 = "d1_OF_DATA", ap2 = "d2_OF_DATA", apNoData = "noData_OF_DATA"
        package static let finiteValues = allCases
        package static var defaultValue: Self { .noData }
        package var tlaValue: TLAValue {
            switch self {
            case .d1, .d2, .noData: .constant(rawValue)
            case .ap1, .ap2, .apNoData: .string(rawValue)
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

    package struct Line: Sendable, Hashable, FormalCollectionElement {
        package let state: CacheState
        package let data: Payload
    }
    package struct Message: Sendable, Hashable, FormalCollectionElement {
        package let cmd: Command
        package let data: Payload
    }

    package struct Configuration {
        @TLADomain(NonEmptySubsets(of: Set<Node>([.n1, .n2, .ap1, .ap2]).assuming(FormalSet<Node>.self)))
        package let nodes: FormalSet<Node>
        @TLADomain(Set<Node>([.noNode, .apNoNode]))
        package let noNode: Node
        @TLADomain(NonEmptySubsets(of: Set<Payload>([.d1, .d2, .ap1, .ap2]).assuming(FormalSet<Payload>.self)))
        package let data: FormalSet<Payload>
        @TLADomain(Set<Payload>([.noData, .apNoData]))
        package let noData: Payload
    }

    package struct State {
        package var cache: FormalDictionary<Node, Line>
        @TLAName("chan1") package var requestChannel: FormalDictionary<Node, Message>
        @TLAName("chan2") package var responseChannel: FormalDictionary<Node, Message>
        @TLAName("chan3") package var acknowledgementChannel: FormalDictionary<Node, Message>
        @TLAName("invSet") package var awaitingInvalidation: FormalSet<Node>
        @TLAName("shrSet") package var sharers: FormalSet<Node>
        @TLAName("exGntd") package var exclusiveGranted: Bool = false
        @TLAName("curCmd") package var currentCommand: Command = Command.empty
        @TLAName("curPtr") package var requester: Node
        @TLAName("memData") package var memoryData: Payload
        @TLAName("auxData") package var latestData: Payload
    }

    package enum Action: Hashable, Sendable {
        @TLAName("Store") case writeData(node: Node, value: Payload)
        @TLAName("SendReq") case sendRequest(node: Node)
        @TLAName("RecvReq") case receiveRequest(node: Node)
        @TLAName("SendInv") case sendInvalidation(node: Node)
        @TLAName("SendInvAck") case acknowledgeInvalidation(node: Node)
        @TLAName("RecvInvAck") case receiveAcknowledgement(node: Node)
        @TLAName("SendGnt") case sendGrant(node: Node)
        @TLAName("RecvGnt") case receiveGrant(node: Node)
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "GermanData") { (scope: SpecificationScope, config: Configuration.Fields) in
            let nodes = config.nodes
            let noNode = config.noNode
            let data = config.data
            let noData = config.noData
            Assume(!nodes.contains(noNode))
            Assume(!data.contains(noData))
            let payloads = data.inserting(noData)
            let requests = SetExpr<Command>.literal(.requestShared, .requestExclusive)
            let grants = SetExpr<Command>.literal(.grantShared, .grantExclusive)
            let emptyChannel = FormalDictionary<Node, Message>.mapping(over: nodes) { _ in
                Message.expression(cmd: Command.empty, data: noData)
            }
            let state = State.initially(in: scope,
                cache: .value(FormalDictionary<Node, Line>.mapping(over: nodes) { _ in
                    Line.expression(state: CacheState.invalid, data: noData)
                }),
                requestChannel: .value(emptyChannel), responseChannel: .value(emptyChannel),
                acknowledgementChannel: .value(emptyChannel), awaitingInvalidation: .value(FormalSet<Node>()),
                sharers: .value(FormalSet<Node>()), requester: .value(noNode),
                memoryData: .oneOf(data), latestData: .value(State.initial(\.memoryData)))

            Do(Action.Label.writeData, over: nodes, data) { node, d in
                Guard(state.cache[node].state == CacheState.exclusive)
                state.cache[node].data.set(d)
                state.latestData.set(d)
            }
            Do(Action.Label.sendRequest, over: nodes) { node in
                Guard(state.requestChannel[node].cmd == Command.empty)
                With(requests) { c in
                    Guard(state.cache[node].state == CacheState.invalid || (c == Command.requestExclusive && state.cache[node].state == CacheState.shared))
                    state.requestChannel[node].cmd.set(c)
                }
            }
            Do(Action.Label.receiveRequest, over: nodes) { node in
                Guard(state.currentCommand == Command.empty && requests.contains(state.requestChannel[node].cmd))
                state.currentCommand.set(state.requestChannel[node].cmd)
                state.requester.set(node)
                state.requestChannel[node].cmd.set(Command.empty)
                state.awaitingInvalidation.set(state.sharers)
            }
            Do(Action.Label.sendInvalidation, over: nodes) { node in
                Guard(state.responseChannel[node].cmd == Command.empty && state.awaitingInvalidation.contains(node))
                Guard(state.currentCommand == Command.requestExclusive || (state.currentCommand == Command.requestShared && state.exclusiveGranted))
                state.responseChannel[node].cmd.set(Command.invalidate)
                state.awaitingInvalidation.remove(node)
            }
            Do(Action.Label.acknowledgeInvalidation, over: nodes) { node in
                Guard(state.responseChannel[node].cmd == Command.invalidate && state.acknowledgementChannel[node].cmd == Command.empty)
                state.responseChannel[node].cmd.set(Command.empty)
                state.responseChannel[node].data.set(noData)
                state.acknowledgementChannel[node].cmd.set(Command.acknowledge)
                let dataToReturn: Expr<Payload> = If(state.cache[node].state == CacheState.exclusive,
                    then: state.cache[node].data, else: noData)
                state.acknowledgementChannel[node].data.set(dataToReturn)
                state.cache[node].state.set(CacheState.invalid)
                state.cache[node].data.set(noData)
            }
            Do(Action.Label.receiveAcknowledgement, over: nodes) { node in
                Guard(state.acknowledgementChannel[node].cmd == Command.acknowledge && state.currentCommand != Command.empty)
                state.acknowledgementChannel[node].cmd.set(Command.empty)
                state.sharers.remove(node)
                If(state.exclusiveGranted) {
                    state.memoryData.set(state.acknowledgementChannel[node].data)
                    state.acknowledgementChannel[node].data.set(noData)
                    state.exclusiveGranted.set(false)
                }
            }
            Do(Action.Label.sendGrant, over: nodes) { node in
                Guard(requests.contains(state.currentCommand) && state.requester == node && state.responseChannel[node].cmd == Command.empty)
                Guard(!state.exclusiveGranted && (state.currentCommand != Command.requestExclusive || state.sharers.isEmpty))
                state.responseChannel[node].cmd.set(If(state.currentCommand == Command.requestShared, then: Command.grantShared, else: Command.grantExclusive))
                state.responseChannel[node].data.set(state.memoryData)
                state.sharers.insert(node)
                state.exclusiveGranted.set(state.currentCommand == Command.requestExclusive)
                state.currentCommand.set(Command.empty)
                state.requester.set(noNode)
            }
            Do(Action.Label.receiveGrant, over: nodes) { node in
                Guard(grants.contains(state.responseChannel[node].cmd))
                state.cache[node].state.set(If(state.responseChannel[node].cmd == Command.grantShared, then: CacheState.shared, else: CacheState.exclusive))
                state.cache[node].data.set(state.responseChannel[node].data)
                state.responseChannel[node].cmd.set(Command.empty)
                state.responseChannel[node].data.set(noData)
            }

            Invariant("TypeOK") {
                state.cache.keys == nodes && nodes.allSatisfy { node in
                    SetExpr<CacheState>.literal(.invalid, .shared, .exclusive).contains(state.cache[node].state) && payloads.contains(state.cache[node].data)
                }
                state.requestChannel.keys == nodes && nodes.allSatisfy { node in
                    SetExpr<Command>.literal(.empty, .requestShared, .requestExclusive).contains(state.requestChannel[node].cmd) && payloads.contains(state.requestChannel[node].data)
                }
                state.responseChannel.keys == nodes && nodes.allSatisfy { node in
                    SetExpr<Command>.literal(.empty, .invalidate, .grantShared, .grantExclusive).contains(state.responseChannel[node].cmd) && payloads.contains(state.responseChannel[node].data)
                }
                state.acknowledgementChannel.keys == nodes && nodes.allSatisfy { node in
                    SetExpr<Command>.literal(.empty, .acknowledge).contains(state.acknowledgementChannel[node].cmd) && payloads.contains(state.acknowledgementChannel[node].data)
                }
                state.awaitingInvalidation.isSubset(of: nodes) && state.sharers.isSubset(of: nodes)
                Set<Bool>([false, true]).contains(state.exclusiveGranted)
                SetExpr<Command>.literal(.empty, .requestShared, .requestExclusive).contains(state.currentCommand)
                nodes.contains(state.requester) || state.requester == noNode
                data.contains(state.memoryData) && data.contains(state.latestData)
            }
            Invariant("Coherence") {
                nodes.allSatisfy { node in nodes.allSatisfy { peer in
                    node == peer || ((state.cache[node].state != CacheState.exclusive || state.cache[peer].state == CacheState.invalid) &&
                            (state.cache[node].state != CacheState.shared || state.cache[peer].state == CacheState.invalid || state.cache[peer].state == CacheState.shared))
                } }
            }
            Invariant("DataProp") {
                state.exclusiveGranted || state.memoryData == state.latestData
                nodes.allSatisfy { node in state.cache[node].state == CacheState.invalid || state.cache[node].data == state.latestData }
            }
            Invariant("TransactionConsistency") { (state.currentCommand == Command.empty) == (state.requester == noNode) }
            Invariant("DirectoryAccurate") {
                nodes.allSatisfy { node in (state.cache[node].state != CacheState.shared && state.cache[node].state != CacheState.exclusive) || state.sharers.contains(node) }
            }
            Invariant("ExclusiveIsolation") {
                nodes.allSatisfy { node in state.cache[node].state != CacheState.exclusive || (state.exclusiveGranted && nodes.allSatisfy { peer in
                    node == peer || (state.cache[peer].state == CacheState.invalid && !grants.contains(state.responseChannel[peer].cmd) && state.acknowledgementChannel[peer].cmd != Command.acknowledge)
                }) }
            }
            Invariant("WritebackCarriesLatest") {
                nodes.allSatisfy { node in
                    state.acknowledgementChannel[node].cmd != Command.acknowledge || state.currentCommand == Command.empty || !state.exclusiveGranted ||
                        (state.acknowledgementChannel[node].data == state.latestData && nodes.allSatisfy { peer in
                            node == peer || (state.cache[peer].state != CacheState.exclusive && state.responseChannel[peer].cmd != Command.grantExclusive && state.acknowledgementChannel[peer].cmd != Command.acknowledge)
                        })
                }
            }
            let abstract = Instance(of: APGermanControlModel.Machine.self) {
                Bind(\.nodes, projecting: nodes)
                Bind(\.noNode, projecting: noNode)
                Bind(\.other, projecting: Node.other)
            }
            Refinement("Refinement", instance: abstract, behavior: .initialAndNext) {
                Map(\.cache, projecting: Dictionary<Node, CacheState>.mapping(over: nodes) { node in state.cache[node].state })
                Map(\.requestChannel, projecting: Dictionary<Node, Command>.mapping(over: nodes) { node in state.requestChannel[node].cmd })
                Map(\.responseChannel, projecting: Dictionary<Node, Command>.mapping(over: nodes) { node in state.responseChannel[node].cmd })
                Map(\.acknowledgementChannel, projecting: Dictionary<Node, Command>.mapping(over: nodes) { node in state.acknowledgementChannel[node].cmd })
                Map(\.awaitingInvalidation, projecting: state.awaitingInvalidation)
                Map(\.sharers, projecting: state.sharers)
                Map(\.exclusiveGranted, from: state.exclusiveGranted)
                Map(\.currentCommand, projecting: state.currentCommand)
                Map(\.requester, projecting: state.requester)
            }
            let symmetry = Symmetry(independently: nodes, data)
            symmetry
        }
    }
}

package enum APGermanDataChecks {
    package typealias Run = APGermanDataModel.Machine.ValidationScenario

    package static var upstream: Run {
        get throws {
            try .run("Upstream",
                configuration: .init(nodes: [.ap1, .ap2], noNode: .apNoNode, data: [.ap1, .ap2], noData: .apNoData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest])
        }
    }

    package static var mcGermanData: Run {
        get throws {
            try .run("MCGermanData",
                configuration: .init(nodes: [.n1, .n2], noNode: .noNode, data: [.d1, .d2], noData: .noData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest, .Refinement],
                symmetry: .symmetry)
        }
    }

    package static var singleNode: Run {
        get throws {
            try .run("SingleNode",
                configuration: .init(nodes: [.n2], noNode: .noNode, data: [.d1, .d2], noData: .noData),
                checking: [.TypeOK, .Coherence, .DataProp, .TransactionConsistency, .DirectoryAccurate, .ExclusiveIsolation, .WritebackCarriesLatest, .Refinement],
                symmetry: .symmetry)
        }
    }

    package static var scenarios: [Run] { get throws { try [upstream, mcGermanData, singleNode] } }
}
