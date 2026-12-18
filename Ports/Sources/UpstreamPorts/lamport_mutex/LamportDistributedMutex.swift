// Processes order requests by Lamport timestamps and acknowledge them over pairwise FIFO links.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/lamport_mutex/LamportMutex.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel(named: "MCLamportMutex")
package struct LamportDistributedMutexModel {
    package enum MessageKind: String, CaseIterable {
        case request = "req", acknowledgement = "ack", release = "rel"
    }

    package struct Message: Hashable, Sendable {
        package let type: MessageKind
        package let clock: Int
    }

    @TLAName("N") package let processCount: Int
    @TLAName("maxClock") package let maximumClock: Int
    @TLAName("MaxNat") package let maximumNatural: Int

    @TLAName("clock") private(set) package var clocks: [Int: Int]
    @TLAName("req") private(set) package var requests: [Int: [Int: Int]]
    @TLAName("ack") private(set) package var acknowledgements: [Int: Set<Int>]
    private(set) package var network: [Int: [Int: [Message]]]
    @TLAName("crit") private(set) package var inCriticalSection: Set<Int> = []

    init(processCount: Int, maximumClock: Int, maximumNatural: Int) {
        self.processCount = processCount
        self.maximumClock = maximumClock
        self.maximumNatural = maximumNatural
        clocks = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, 1) })
        requests = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in
            (process, Dictionary(uniqueKeysWithValues: (1...processCount).map { peer in (peer, 0) }))
        })
        acknowledgements = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, Set<Int>()) })
        network = Dictionary(uniqueKeysWithValues: (1...processCount).map { sender in
            (sender, Dictionary(uniqueKeysWithValues: (1...processCount).map { receiver in (receiver, [Message]()) }))
        })
    }

    var processes: ClosedRange<Int> { 1...processCount }
    var naturals: ClosedRange<Int> { 0...maximumNatural }
    var timestamps: ClosedRange<Int> { 1...maximumNatural }
    var messages: Set<Message> {
        Set(timestamps.map { time in Message(type: MessageKind.request, clock: time) }).union([
            Message(type: MessageKind.acknowledgement, clock: 0), Message(type: MessageKind.release, clock: 0)
        ])
    }
    @Assumption var validBound: Bool { maximumNatural >= 0 }
    @Assumption var validProcessCount: Bool { naturals.contains(processCount) }
    @Assumption var validClockBound: Bool { naturals.contains(maximumClock) }

    static func broadcasting(_ message: Message, from sender: Int, links: [Int: [Message]], count: Int) -> [Int: [Message]] {
        Dictionary(uniqueKeysWithValues: (1...count).map { recipient in
            (recipient, sender == recipient ? links[recipient]! : links[recipient]! + [message])
        })
    }

    @TLAName("Request") @Action mutating func request(@In(\Self.processes) requester: Int) throws {
        try require(requests[requester]![requester]! == 0)
        requests[requester]![requester] = clocks[requester]!
        network[requester] = Self.broadcasting(Message(type: .request, clock: clocks[requester]!),
            from: requester, links: network[requester]!, count: processCount)
        acknowledgements[requester] = Set([requester])
    }

    @TLAName("ReceiveRequest") @Action mutating func receiveRequest(
        @In(\Self.processes) receiver: Int, @In(\Self.processes) sender: Int
    ) throws {
        try require(receiver != sender && !network[sender]![receiver]!.isEmpty)
        let message = network[sender]![receiver]![0]
        try require(message.type == .request)
        requests[receiver]![sender] = message.clock
        clocks[receiver] = (message.clock > clocks[receiver]! ? message.clock : clocks[receiver]!) + 1
        network[sender]![receiver] = Array(network[sender]![receiver]!.dropFirst())
        network[receiver]![sender]!.append(Message(type: .acknowledgement, clock: 0))
    }

    @TLAName("ReceiveAck") @Action mutating func receiveAcknowledgement(
        @In(\Self.processes) receiver: Int, @In(\Self.processes) sender: Int
    ) throws {
        try require(receiver != sender && !network[sender]![receiver]!.isEmpty)
        try require(network[sender]![receiver]![0].type == .acknowledgement)
        acknowledgements[receiver] = acknowledgements[receiver]!.union([sender])
        network[sender]![receiver] = Array(network[sender]![receiver]!.dropFirst())
    }

    @TLAName("Enter") @Action mutating func enter(@In(\Self.processes) requester: Int) throws {
        try require(acknowledgements[requester]! == Set(processes))
        try require(processes.allSatisfy { peer in
            peer == requester || requests[requester]![peer]! == 0 || requests[requester]![requester]! < requests[requester]![peer]!
                || (requests[requester]![requester]! == requests[requester]![peer]! && requester < peer)
        })
        inCriticalSection.insert(requester)
    }

    @TLAName("Exit") @Action mutating func exit(@In(\Self.processes) requester: Int) throws {
        try require(inCriticalSection.contains(requester))
        inCriticalSection.remove(requester)
        network[requester] = Self.broadcasting(Message(type: .release, clock: 0),
            from: requester, links: network[requester]!, count: processCount)
        requests[requester]![requester] = 0
        acknowledgements[requester] = Set<Int>()
    }

    @TLAName("ReceiveRelease") @Action mutating func receiveRelease(
        @In(\Self.processes) receiver: Int, @In(\Self.processes) sender: Int
    ) throws {
        try require(receiver != sender && !network[sender]![receiver]!.isEmpty)
        try require(network[sender]![receiver]![0].type == .release)
        requests[receiver]![sender] = 0
        network[sender]![receiver] = Array(network[sender]![receiver]!.dropFirst())
    }

    @Constraint var boundedClocks: Bool { processes.allSatisfy { process in clocks[process]! <= maximumClock } }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let population = Set(processes)
        return inCriticalSection.isSubset(of: population) && Set(clocks.keys) == population && Set(requests.keys) == population
            && Set(acknowledgements.keys) == population && Set(network.keys) == population
            && processes.allSatisfy { sender in
                timestamps.contains(clocks[sender]!) && acknowledgements[sender]!.isSubset(of: population)
                    && Set(requests[sender]!.keys) == population && Set(network[sender]!.keys) == population
                    && processes.allSatisfy { receiver in
                        naturals.contains(requests[sender]![receiver]!) && network[sender]![receiver]!.allSatisfy { messages.contains($0) }
                    }
            }
    }
    @TLAName("BoundedNetwork") @Invariant var boundedNetwork: Bool {
        processes.allSatisfy { sender in processes.allSatisfy { receiver in network[sender]![receiver]!.count <= 3 } }
    }
    @TLAName("Mutex") @Invariant var mutex: Bool { inCriticalSection.count <= 1 }
}

package enum LamportDistributedMutexChecks {
    package typealias Run = LamportDistributedMutexModel.Machine.ValidationScenario

    package static let upstream = run("Upstream", .init(processCount: 3, maximumClock: 6, maximumNatural: 7))
    package static let twoProcesses = run("TwoProcesses", .init(processCount: 2, maximumClock: 3, maximumNatural: 4))

    private static func run(_ name: String, _ configuration: LamportDistributedMutexModel.Configuration) -> Run {
        .run(name, configuration: configuration, checking: [.TypeOK, .BoundedNetwork, .Mutex])
    }
}
