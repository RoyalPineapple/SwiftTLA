// Two caches exchange grants, invalidations and data. A writeback from the exclusive holder updates memory.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/GermanProtocol/GermanData.tla

import GermanProtocolTypes
import SwiftTLA
import SwiftTLAMacros

@PortModel(named: "GermanData")
package struct APGermanDataModel {
    package enum Payload: String, CaseIterable {
        case d1, d2, noData
        case ap1 = "d1_OF_DATA", ap2 = "d2_OF_DATA", apNoData = "noData_OF_DATA"
        package static var defaultValue: Self { .noData }
        package var tlaValue: TLAValue {
            switch self {
            case .d1, .d2, .noData: .constant(rawValue)
            case .ap1, .ap2, .apNoData: .string(rawValue)
            }
        }
    }

    package struct Line: Sendable, Hashable {
        package var state: CacheState
        package var data: Payload
    }
    package struct Message: Sendable, Hashable {
        package var cmd: Command
        package var data: Payload
    }

    @TLADomain(NonEmptySubsets(of: Set<Node>([.n1, .n2, .ap1, .ap2]).assuming(Set<Node>.self)))
    package let nodes: Set<Node>
    @TLADomain(Set<Node>([.noNode, .apNoNode]))
    package let noNode: Node
    @TLADomain(NonEmptySubsets(of: Set<Payload>([.d1, .d2, .ap1, .ap2]).assuming(Set<Payload>.self)))
    package let data: Set<Payload>
    @TLADomain(Set<Payload>([.noData, .apNoData]))
    package let noData: Payload

    private(set) package var cache: [Node: Line]
    @TLAName("chan1") private(set) package var requestChannel: [Node: Message]
    @TLAName("chan2") private(set) package var responseChannel: [Node: Message]
    @TLAName("chan3") private(set) package var acknowledgementChannel: [Node: Message]
    @TLAName("invSet") private(set) package var awaitingInvalidation: Set<Node> = []
    @TLAName("shrSet") private(set) package var sharers: Set<Node> = []
    @TLAName("exGntd") private(set) package var exclusiveGranted: Bool = false
    @TLAName("curCmd") private(set) package var currentCommand: Command = Command.empty
    @TLAName("curPtr") private(set) package var requester: Node
    @TLAName("memData") private(set) package var memoryData: Payload
    @TLAName("auxData") private(set) package var latestData: Payload

    static let requests = Set<Command>([.requestShared, .requestExclusive])
    static let grants = Set<Command>([.grantShared, .grantExclusive])
    var payloads: Set<Payload> { data.union(Set([noData])) }

    init(nodes: Set<Node>, noNode: Node, data: Set<Payload>, noData: Payload) {
        self.nodes = nodes
        self.noNode = noNode
        self.data = data
        self.noData = noData
        cache = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Line(state: .invalid, data: noData)) })
        requestChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Message(cmd: .empty, data: noData)) })
        responseChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Message(cmd: .empty, data: noData)) })
        acknowledgementChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Message(cmd: .empty, data: noData)) })
        requester = noNode
        memoryData = anyOf(data)
        latestData = memoryData
    }

    @Assumption var validNodes: Bool { !nodes.contains(noNode) }
    @Assumption var validData: Bool { !data.contains(noData) }

    @TLAName("Store") @Action mutating func writeData(@In(\Self.nodes) node: Node, @In(\Self.data) value: Payload) throws {
        try require(cache[node]!.state == .exclusive)
        cache[node]!.data = value
        latestData = value
    }

    @TLAName("SendReq") @Action mutating func sendRequest(@In(\Self.nodes) node: Node) throws {
        try require(requestChannel[node]!.cmd == .empty)
        let command = try oneOf(Self.requests)
        try require(cache[node]!.state == .invalid || (command == .requestExclusive && cache[node]!.state == .shared))
        requestChannel[node]!.cmd = command
    }

    @TLAName("RecvReq") @Action mutating func receiveRequest(@In(\Self.nodes) node: Node) throws {
        try require(currentCommand == .empty && Self.requests.contains(requestChannel[node]!.cmd))
        currentCommand = requestChannel[node]!.cmd
        requester = node
        requestChannel[node]!.cmd = .empty
        awaitingInvalidation = sharers
    }

    @TLAName("SendInv") @Action mutating func sendInvalidation(@In(\Self.nodes) node: Node) throws {
        try require(responseChannel[node]!.cmd == .empty && awaitingInvalidation.contains(node))
        try require(currentCommand == .requestExclusive || (currentCommand == .requestShared && exclusiveGranted))
        responseChannel[node]!.cmd = .invalidate
        awaitingInvalidation.remove(node)
    }

    @TLAName("SendInvAck") @Action mutating func acknowledgeInvalidation(@In(\Self.nodes) node: Node) throws {
        try require(responseChannel[node]!.cmd == .invalidate && acknowledgementChannel[node]!.cmd == .empty)
        responseChannel[node]!.cmd = .empty
        responseChannel[node]!.data = noData
        acknowledgementChannel[node]!.cmd = .acknowledge
        let dataToReturn = cache[node]!.state == .exclusive ? cache[node]!.data : noData
        acknowledgementChannel[node]!.data = dataToReturn
        cache[node]!.state = .invalid
        cache[node]!.data = noData
    }

    @TLAName("RecvInvAck") @Action mutating func receiveAcknowledgement(@In(\Self.nodes) node: Node) throws {
        try require(acknowledgementChannel[node]!.cmd == .acknowledge && currentCommand != .empty)
        acknowledgementChannel[node]!.cmd = .empty
        sharers.remove(node)
        if exclusiveGranted {
            memoryData = acknowledgementChannel[node]!.data
            acknowledgementChannel[node]!.data = noData
            exclusiveGranted = false
        }
    }

    @TLAName("SendGnt") @Action mutating func sendGrant(@In(\Self.nodes) node: Node) throws {
        try require(Self.requests.contains(currentCommand) && requester == node && responseChannel[node]!.cmd == .empty)
        try require(!exclusiveGranted && (currentCommand != .requestExclusive || sharers.isEmpty))
        responseChannel[node]!.cmd = currentCommand == .requestShared ? Command.grantShared : Command.grantExclusive
        responseChannel[node]!.data = memoryData
        sharers.insert(node)
        exclusiveGranted = currentCommand == .requestExclusive
        currentCommand = .empty
        requester = noNode
    }

    @TLAName("RecvGnt") @Action mutating func receiveGrant(@In(\Self.nodes) node: Node) throws {
        try require(Self.grants.contains(responseChannel[node]!.cmd))
        cache[node]!.state = responseChannel[node]!.cmd == .grantShared ? CacheState.shared : CacheState.exclusive
        cache[node]!.data = responseChannel[node]!.data
        responseChannel[node]!.cmd = .empty
        responseChannel[node]!.data = noData
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(cache.keys) == nodes && nodes.allSatisfy { node in
            CacheState.allCases.contains(cache[node]!.state) && payloads.contains(cache[node]!.data)
        }
            && Set(requestChannel.keys) == nodes && nodes.allSatisfy { node in
                [Command.empty, .requestShared, .requestExclusive].contains(requestChannel[node]!.cmd)
                    && payloads.contains(requestChannel[node]!.data)
            }
            && Set(responseChannel.keys) == nodes && nodes.allSatisfy { node in
                [Command.empty, .invalidate, .grantShared, .grantExclusive].contains(responseChannel[node]!.cmd)
                    && payloads.contains(responseChannel[node]!.data)
            }
            && Set(acknowledgementChannel.keys) == nodes && nodes.allSatisfy { node in
                [Command.empty, .acknowledge].contains(acknowledgementChannel[node]!.cmd)
                    && payloads.contains(acknowledgementChannel[node]!.data)
            }
            && awaitingInvalidation.isSubset(of: nodes) && sharers.isSubset(of: nodes)
            && (currentCommand == .empty || Self.requests.contains(currentCommand))
            && (nodes.contains(requester) || requester == noNode)
            && data.contains(memoryData) && data.contains(latestData)
    }

    @TLAName("Coherence") @Invariant var coherence: Bool {
        nodes.allSatisfy { node in nodes.allSatisfy { peer in
            node == peer || ((cache[node]!.state != .exclusive || cache[peer]!.state == .invalid)
                && (cache[node]!.state != .shared || cache[peer]!.state == .invalid || cache[peer]!.state == .shared))
        } }
    }

    @TLAName("DataProp") @Invariant var dataProperty: Bool {
        (exclusiveGranted || memoryData == latestData)
            && nodes.allSatisfy { node in cache[node]!.state == .invalid || cache[node]!.data == latestData }
    }

    @TLAName("TransactionConsistency") @Invariant var transactionConsistency: Bool {
        (currentCommand == .empty) == (requester == noNode)
    }

    @TLAName("DirectoryAccurate") @Invariant var directoryAccurate: Bool {
        nodes.allSatisfy { node in
            (cache[node]!.state != .shared && cache[node]!.state != .exclusive) || sharers.contains(node)
        }
    }

    @TLAName("ExclusiveIsolation") @Invariant var exclusiveIsolation: Bool {
        nodes.allSatisfy { node in cache[node]!.state != .exclusive || (exclusiveGranted && nodes.allSatisfy { peer in
            node == peer || (cache[peer]!.state == .invalid && !Self.grants.contains(responseChannel[peer]!.cmd)
                && acknowledgementChannel[peer]!.cmd != .acknowledge)
        }) }
    }

    @TLAName("WritebackCarriesLatest") @Invariant var writebackCarriesLatest: Bool {
        nodes.allSatisfy { node in
            acknowledgementChannel[node]!.cmd != .acknowledge || currentCommand == .empty || !exclusiveGranted
                || (acknowledgementChannel[node]!.data == latestData && nodes.allSatisfy { peer in
                    node == peer || (cache[peer]!.state != .exclusive && responseChannel[peer]!.cmd != .grantExclusive
                        && acknowledgementChannel[peer]!.cmd != .acknowledge)
                })
        }
    }

    @TLAName("Refinement") @Refinement(behavior: .initialAndNext)
    var abstract: (configuration: APGermanControlModel.Configuration, state: APGermanControlModel.State) {
        get throws {
            (configuration: try .init(nodes: nodes, noNode: noNode, other: Node.other),
             state: .init(cache: SwiftTLA.formalProjection(Dictionary(uniqueKeysWithValues: nodes.map { node in (node, cache[node]!.state) })),
                          requestChannel: SwiftTLA.formalProjection(Dictionary(uniqueKeysWithValues: nodes.map { node in (node, requestChannel[node]!.cmd) })),
                          responseChannel: SwiftTLA.formalProjection(Dictionary(uniqueKeysWithValues: nodes.map { node in (node, responseChannel[node]!.cmd) })),
                          acknowledgementChannel: SwiftTLA.formalProjection(Dictionary(uniqueKeysWithValues: nodes.map { node in (node, acknowledgementChannel[node]!.cmd) })),
                          awaitingInvalidation: awaitingInvalidation, sharers: sharers, exclusiveGranted: exclusiveGranted,
                          currentCommand: currentCommand, requester: requester))
        }
    }

    @Symmetry var symmetry: (Set<Node>, Set<Payload>) { (nodes, data) }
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
