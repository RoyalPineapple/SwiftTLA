// A process relays ECHO on acceptance. A crash removes that process from the correct set.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/bcastFolklore/bcastFolklore.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("bcastFolklore") @TLAModel
package struct FolkloreBroadcastModel {
    package enum MessageKind: String, CaseIterable, Sendable {
        case echo = "ECHO"
    }

    /// Upstream `<<p, "ECHO">>`: an ECHO sent by `sender`.
    package struct Message: Hashable, Sendable {
        package let sender: Int
        package let kind: MessageKind
    }

    package enum Phase: String, CaseIterable, Sendable {
        case v0 = "V0", v1 = "V1", ac = "AC", cr = "CR"
    }

    enum Move: CaseIterable { case originate, echo, crash, stutter }

    @TLAName("N") package let processCount: Int
    @TLAName("T") package let threshold: Int
    @TLAName("F") package let faultLimit: Int

    @TLAName("Corr") private(set) package var correct: Set<Int>
    @TLAName("nCrashed") private(set) package var crashes = 0
    @TLAName("pc") private(set) package var phases: TotalMap<Int, Phase>
    @TLAName("rcvd") private(set) package var inboxes: TotalMap<Int, Set<Message>>
    private(set) package var sent: Set<Message> = []

    var processes: Set<Int> { Set(1...processCount) }
    var messages: Set<Message> { Set(processes.map { process in Message(sender: process, kind: MessageKind.echo) }) }
    var accepted: Bool { correct.contains { process in phases[process] == .ac } }
    var allAccepted: Bool { correct.allSatisfy { process in phases[process] == .ac } }

    init(processCount: Int, threshold: Int, faultLimit: Int) {
        self.processCount = processCount
        self.threshold = threshold
        self.faultLimit = faultLimit
        correct = Set(1...processCount)
        phases = #anyOf(TotalMap.all(from: 1...processCount, to: [Phase.v0, Phase.v1]))
        inboxes = TotalMap(keys: 1...processCount, repeating: Set<Message>())
    }

    @Assumption var validThreshold: Bool {
        processCount > 0 && threshold >= faultLimit && faultLimit >= 0 && threshold <= (processCount - 1) / 2
    }

    @TLAName("Step") @Action mutating func deliverOrCrash(@In(\Self.processes) process: Int) throws {
        try #when(correct.contains(process) && phases[process] != .cr)
        // A delivery keeps what the process has and adds some of the sent messages it lacks.
        try #when(inboxes[process].isSubset(of: sent))
        let arrivals = try #oneOf(Set.all(subsetsOf: sent.subtracting(inboxes[process])))
        inboxes[process].formUnion(arrivals)
        let move = try #oneOf(Move.allCases)
        switch move {
        case .originate:
            try #when(phases[process] == .v1)
            phases[process] = .ac
            sent.insert(Message(sender: process, kind: MessageKind.echo))
        case .echo:
            try #when((phases[process] == .v0 || phases[process] == .v1) && !inboxes[process].isEmpty)
            phases[process] = .ac
            sent.insert(Message(sender: process, kind: MessageKind.echo))
        case .crash:
            try #when(crashes < faultLimit)
            crashes += 1
            phases[process] = .cr
            correct.remove(process)
        case .stutter:
            break
        }
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next, preserving: crashes) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let members = processes
        return sent.allSatisfy { members.contains($0.sender) }
            && Set(phases.keys) == members
            && Set(inboxes.keys) == members
            && inboxes.values.allSatisfy { inbox in inbox.allSatisfy { members.contains($0.sender) } }
            && (0...processCount).contains(crashes) && correct.isSubset(of: members)
    }

    @TLAName("UnforgLtl") @Temporal var unforgeability: TemporalProperty {
        .conditional(correct.allSatisfy { process in phases[process] == .v0 }, then: .always(!accepted), else: .always(true))
    }

    @TLAName("CorrLtl") @Temporal var correctness: TemporalProperty {
        .conditional(correct.allSatisfy { process in phases[process] == .v1 }, then: .eventually(accepted), else: .always(true))
    }

    @TLAName("RelayLtl") @Temporal var relay: TemporalProperty { .leadsTo(accepted, allAccepted) }

    @TLAName("ReliableChan") @Temporal var reliableChannel: TemporalProperty {
        // An unsent ECHO witnesses the existential. After all sends, deliveries persist and correct only shrinks.
        .leadsTo(messages.isSubset(of: sent), messages.contains { message in
            correct.allSatisfy { process in inboxes[process].contains(message) }
        })
    }
}
