// Correct processes relay ECHO messages after a threshold and accept after a second threshold.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bcastByz/bcastByz.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("bcastByz") @TLAModel
package struct ByzantineBroadcastModel {
    package enum MessageKind: String, CaseIterable, Sendable {
        case echo = "ECHO"
    }

    /// Upstream's `<<sender, "ECHO">>` message.
    package struct Message: Hashable, Sendable { package let sender: Int; package let kind: MessageKind }

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", se = "SE", ac = "AC"
    }

    enum Move: CaseIterable { case stutter, receive }
    enum Reception: CaseIterable { case relay, accept }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let threshold: Int
    @TLAName("F") package let faultLimit: Int
    package let noBroadcast: Bool

    @TLAName("Corr") private(set) package var correct: Set<Int>
    @TLAName("Faulty") private(set) package var faulty: Set<Int>
    @TLAName("pc") private(set) package var phases: TotalMap<Int, Phase>
    @TLAName("rcvd") private(set) package var inboxes: TotalMap<Int, Set<Message>>
    private(set) package var sent: Set<Message> = []

    var processes: Set<Int> { Set(1...processCount) }
    static func echo(from sender: Int) -> Message { Message(sender: sender, kind: MessageKind.echo) }
    var messages: Set<Message> { Set(processes.map { process in Self.echo(from: process) }) }
    var byzantineMessages: Set<Message> { Set(faulty.map { process in Self.echo(from: process) }) }
    var receivedFromFaulty: TotalMap<Int, Set<Message>> {
        TotalMap(keys: correct) { receiver in inboxes[receiver].intersection(byzantineMessages) }
    }
    var allAccept: Bool { correct.allSatisfy { process in phases[process] == .ac } }
    var someAccept: Bool { correct.contains { process in phases[process] == .ac } }

    init(processCount: Int, threshold: Int, faultLimit: Int, noBroadcast: Bool) {
        self.processCount = processCount
        self.threshold = threshold
        self.faultLimit = faultLimit
        self.noBroadcast = noBroadcast
        correct = #anyOf(Set.all(subsetsOf: 1...processCount).filter { members in members.count == processCount - faultLimit })
        faulty = Set(1...processCount).subtracting(correct)
        phases = #anyOf(TotalMap.all(from: 1...processCount, to: noBroadcast ? Set([Phase.v0]) : Set([Phase.v0, Phase.v1])))
        inboxes = TotalMap(keys: 1...processCount, repeating: Set<Message>())
    }

    @Assumption var validThreshold: Bool {
        processCount > 0 && threshold >= faultLimit && faultLimit >= 0 && threshold <= (processCount - 1) / 3
    }

    @TLAName("Next") @Action mutating func deliverOrRelay() throws {
        let move = try #oneOf(Move.allCases)
        if move == .receive {
            let relayThreshold = processCount - 2 * threshold
            let acceptThreshold = processCount - threshold
            let process = try #oneOf(correct)
            let current = phases[process]
            let previouslyReceived = inboxes[process]
            let incoming = try #oneOf(Set.all(subsetsOf: sent.union(byzantineMessages)))
            let received = previouslyReceived.union(incoming)
            let reception = try #oneOf(Reception.allCases)
            switch reception {
            case .relay:
                try #when(current == .v1 || (current == .v0 && received.count >= relayThreshold && received.count < acceptThreshold))
                inboxes[process] = received
                phases[process] = .se
                sent.insert(Self.echo(from: process))
            case .accept:
                try #when(current != .ac && received.count >= acceptThreshold)
                inboxes[process] = received
                phases[process] = .ac
                if current != .se {
                    sent.insert(Self.echo(from: process))
                }
            }
        }
    }

    // Delivery can come solely from correct senders exactly when it adds no faulty message.
    @Fairness var progress: FairnessRule<Action> { .weak(.next, preserving: receivedFromFaulty) }

    // Upstream `pc \in [Proc -> Phases]`: the `Phase` type proves each value, so only the domain is tested.
    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        Set(phases.keys) == processes
            && correct.isSubset(of: processes) && faulty.isSubset(of: processes) && sent.isSubset(of: messages)
            && Set(inboxes.keys) == processes && processes.allSatisfy { process in
                inboxes[process].isSubset(of: sent.union(byzantineMessages))
            }
    }

    @TLAName("FCConstraints") @Invariant var faultConstraints: Bool {
        correct.isSubset(of: processes) && faulty.isSubset(of: processes)
            && correct.union(faulty) == processes && faulty == processes.subtracting(correct)
            && correct.count >= processCount - threshold && faulty.count <= threshold
            && byzantineMessages.isSubset(of: messages) && byzantineMessages.count == faulty.count
    }

    @TLAName("CorrLtl") @Temporal var correctness: TemporalProperty {
        .conditional(correct.allSatisfy { process in phases[process] == .v1 }, then: .eventually(allAccept), else: .always(true))
    }

    @TLAName("RelayLtl") @Temporal var relay: TemporalProperty { .leadsTo(someAccept, allAccept) }

    @TLAName("UnforgLtl") @Temporal var unforgeability: TemporalProperty {
        .conditional(correct.allSatisfy { process in phases[process] == .v0 }, then: .always(!someAccept), else: .always(true))
    }

    @TLAName("Unforg") @Invariant var nobodyAccepts: Bool { !someAccept }
}

package enum ByzantineBroadcastChecks {
    package typealias Run = ByzantineBroadcastModel.Machine.ValidationScenario

    package static let broadcast = broadcast("Broadcast", processCount: 4, threshold: 1, faultLimit: 1)
    package static let noBroadcast = noBroadcast("NoBroadcast", processCount: 10, threshold: 3, faultLimit: 2)
    package static let smallBroadcast = broadcast("SmallBroadcast", processCount: 3, threshold: 0, faultLimit: 0)
    package static let smallNoBroadcast = noBroadcast("SmallNoBroadcast", processCount: 4, threshold: 1, faultLimit: 1)

    private static func broadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .run(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: false),
             checking: [.TypeOK, .FCConstraints, .CorrLtl, .RelayLtl, .UnforgLtl])
    }

    private static func noBroadcast(_ name: String, processCount: Int, threshold: Int, faultLimit: Int) -> Run {
        .run(name, configuration: .init(processCount: processCount, threshold: threshold, faultLimit: faultLimit, noBroadcast: true),
             checking: [.TypeOK, .FCConstraints, .Unforg, .CorrLtl, .RelayLtl], behavior: .initialAndNext)
    }

    package static let scenarios = [broadcast, noBroadcast, smallBroadcast, smallNoBroadcast]
}
