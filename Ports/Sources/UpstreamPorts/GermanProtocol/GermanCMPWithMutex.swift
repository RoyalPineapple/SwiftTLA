// Directory-based cache coherence with two concrete nodes, plus an abstract peer representing all other nodes.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/GermanProtocol/GermanCMPWithMutex.tla

import GermanProtocolTypes
import SwiftTLA
import SwiftTLAMacros

@PortModel(named: "GermanCMPWithMutex")
package struct GermanCMPWithMutexModel {
    @TLADomain(NonEmptySubsets(of: Set<Node>([.n1, .n2, .ap1, .ap2]).assuming(Set<Node>.self)))
    package let nodes: Set<Node>
    @TLADomain(Set<Node>([.noNode, .apNoNode]))
    package let noNode: Node
    @TLADomain(Set<Node>([.other, .apOther]))
    package let other: Node

    private(set) package var cache: [Node: CacheState]
    @TLAName("chan1") private(set) package var requestChannel: [Node: Command]
    @TLAName("chan2") private(set) package var responseChannel: [Node: Command]
    @TLAName("chan3") private(set) package var acknowledgementChannel: [Node: Command]
    @TLAName("invSet") private(set) package var awaitingInvalidation: Set<Node> = []
    @TLAName("shrSet") private(set) package var sharers: Set<Node> = []
    @TLAName("exGntd") private(set) package var exclusiveGranted: Bool = false
    @TLAName("curCmd") private(set) package var currentCommand: Command = Command.empty
    @TLAName("curPtr") private(set) package var requester: Node

    static let requests = Set<Command>([.requestShared, .requestExclusive])
    static let grants = Set<Command>([.grantShared, .grantExclusive])

    init(nodes: Set<Node>, noNode: Node, other: Node) {
        self.nodes = nodes
        self.noNode = noNode
        self.other = other
        cache = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, CacheState.invalid) })
        requestChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Command.empty) })
        responseChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Command.empty) })
        acknowledgementChannel = Dictionary(uniqueKeysWithValues: nodes.map { node in (node, Command.empty) })
        requester = noNode
    }

    @Assumption var validNodes: Bool { !nodes.contains(noNode) }
    @Assumption var validOther: Bool { !nodes.contains(other) && other != noNode }

    @TLAName("SendReq") @Action mutating func sendRequest(@In(\Self.nodes) node: Node) throws {
        try require(requestChannel[node]! == .empty)
        let command = try oneOf(Self.requests)
        try require(cache[node]! == .invalid || (command == .requestExclusive && cache[node]! == .shared))
        requestChannel[node] = command
    }

    @TLAName("RecvReq") @Action mutating func receiveRequest(@In(\Self.nodes) node: Node) throws {
        try require(currentCommand == .empty && Self.requests.contains(requestChannel[node]!))
        currentCommand = requestChannel[node]!
        requester = node
        requestChannel[node] = .empty
        awaitingInvalidation = sharers
    }

    @TLAName("SendInv") @Action mutating func sendInvalidation(@In(\Self.nodes) node: Node) throws {
        try require(responseChannel[node]! == .empty && awaitingInvalidation.contains(node))
        try require(currentCommand == .requestExclusive || (currentCommand == .requestShared && exclusiveGranted))
        responseChannel[node] = .invalidate
        awaitingInvalidation.remove(node)
    }

    @TLAName("SendInvAck") @Action mutating func acknowledgeInvalidation(@In(\Self.nodes) node: Node) throws {
        try require(responseChannel[node]! == .invalidate && acknowledgementChannel[node]! == .empty)
        responseChannel[node] = .empty
        acknowledgementChannel[node] = .acknowledge
        cache[node] = .invalid
    }

    @TLAName("RecvInvAck") @Action mutating func receiveAcknowledgement(@In(\Self.nodes) node: Node) throws {
        try require(acknowledgementChannel[node]! == .acknowledge && currentCommand != .empty)
        acknowledgementChannel[node] = .empty
        sharers.remove(node)
        exclusiveGranted = false
    }

    @TLAName("SendGnt") @Action mutating func sendGrant(@In(\Self.nodes) node: Node) throws {
        try require(Self.requests.contains(currentCommand) && requester == node && responseChannel[node]! == .empty)
        try require(!exclusiveGranted && (currentCommand != .requestExclusive || sharers.isEmpty))
        responseChannel[node] = currentCommand == .requestShared ? Command.grantShared : Command.grantExclusive
        sharers.insert(node)
        exclusiveGranted = currentCommand == .requestExclusive
        currentCommand = .empty
        requester = noNode
    }

    @TLAName("RecvGnt") @Action mutating func receiveGrant(@In(\Self.nodes) node: Node) throws {
        try require(Self.grants.contains(responseChannel[node]!))
        cache[node] = responseChannel[node]! == .grantShared ? CacheState.shared : CacheState.exclusive
        responseChannel[node] = .empty
    }

    @TLAName("ABS_RecvReq") @Action mutating func receiveAbstractRequest() throws {
        try require(currentCommand == .empty)
        let command = try oneOf(Self.requests)
        currentCommand = command
        requester = other
        awaitingInvalidation = sharers
    }

    @TLAName("ABS_SendGnt") @Action mutating func grantAbstractRequest() throws {
        try require(Self.requests.contains(currentCommand) && requester == other && !exclusiveGranted)
        try require(currentCommand != .requestExclusive || sharers.isEmpty)
        exclusiveGranted = currentCommand == .requestExclusive
        currentCommand = .empty
        requester = noNode
    }

    @TLAName("ABS_RecvInvAck") @Action mutating func receiveAbstractAcknowledgement() throws {
        try require(currentCommand != .empty && exclusiveGranted)
        try require(nodes.allSatisfy { peer in
            cache[peer]! != .exclusive && responseChannel[peer]! != .grantExclusive && acknowledgementChannel[peer]! != .acknowledge
        })
        exclusiveGranted = false
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Dictionary.all(from: nodes, to: CacheState.allCases).contains(cache)
            && Dictionary.all(from: nodes, to: [Command.empty, .requestShared, .requestExclusive]).contains(requestChannel)
            && Dictionary.all(from: nodes, to: [Command.empty, .invalidate, .grantShared, .grantExclusive]).contains(responseChannel)
            && Dictionary.all(from: nodes, to: [Command.empty, .acknowledge]).contains(acknowledgementChannel)
            && awaitingInvalidation.isSubset(of: nodes) && sharers.isSubset(of: nodes)
            && (currentCommand == .empty || Self.requests.contains(currentCommand))
            && (nodes.contains(requester) || requester == noNode || requester == other)
    }

    @TLAName("Coherence") @Invariant var coherence: Bool {
        nodes.allSatisfy { node in nodes.allSatisfy { peer in
            node == peer || ((cache[node]! != .exclusive || cache[peer]! == .invalid)
                && (cache[node]! != .shared || cache[peer]! == .invalid || cache[peer]! == .shared))
        } }
    }

    @TLAName("Lemma_1") @Invariant var lemma: Bool {
        nodes.allSatisfy { node in
            acknowledgementChannel[node]! != .acknowledge || currentCommand == .empty || !exclusiveGranted
                || nodes.allSatisfy { peer in
                    node == peer || (cache[peer]! != .exclusive && responseChannel[peer]! != .grantExclusive
                        && acknowledgementChannel[peer]! != .acknowledge)
                }
        }
    }

    @Symmetry var nodeSymmetry: Set<Node> { nodes }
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
