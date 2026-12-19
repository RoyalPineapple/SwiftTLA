// A process receives messages and a fresh failure-detector reading in the same atomic step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/nbacc_ray97/nbacc_ray97.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("nbacc_ray97") @TLAModel
package struct RaynalAtomicCommitModel {
    package enum Vote: String, CaseIterable, Sendable {
        case yes = "YES", no = "NO"
    }

    /// A vote message: the process that sent it and its vote.
    package struct Message: Hashable, Sendable {
        package let process: Int
        package let vote: Vote
    }

    package enum Phase: String, CaseIterable, Sendable {
        case yes = "YES", no = "NO", sent = "SENT", commit = "COMMIT", abort = "ABORT", crash = "CRASH"
    }

    enum Move: CaseIterable {
        case crash, sendYes, sendNo, abort, commit, idle
    }

    @TLAName("N") package let processCount: Int

    @TLAName("pc") private(set) package var phases: TotalMap<Int, Phase>
    private(set) package var sent: Set<Message> = []
    @TLAName("rcvd") private(set) package var inboxes: TotalMap<Int, Set<Message>>
    @TLAName("fd") private(set) package var suspectsFailure: TotalMap<Int, Bool>

    init(processCount: Int) {
        self.processCount = processCount
        phases = #anyOf(TotalMap.all(from: 1...processCount, to: [Phase.yes, Phase.no]))
        inboxes = TotalMap(keys: 1...processCount) { process in Set<Message>() }
        suspectsFailure = #anyOf(TotalMap.all(from: 1...processCount, to: [true, false]))
    }

    var processes: ClosedRange<Int> { 1...processCount }
    var crashed: Set<Int> { Set(processes.filter { phases[$0] == .crash }) }
    var messages: Set<Message> {
        Set(processes.flatMap { process in [Message(process: process, vote: Vote.yes), Message(process: process, vote: Vote.no)] })
    }

    @Assumption var validProcessCount: Bool { processCount >= 0 }

    @TLAName("Step") @Action mutating func advance(@In(\Self.processes) process: Int) throws {
        let phase = phases[process]
        let previouslyReceived = inboxes[process]
        let suspected = try #oneOf([true, false])
        let incoming = try #oneOf(Set.all(subsetsOf: sent))
        let received = previouslyReceived.union(incoming)
        let move = try #oneOf(Move.allCases)
        switch move {
        case .crash:
            try #when(phase != .crash)
            phases[process] = .crash
        case .sendYes:
            try #when(phase == .yes)
            phases[process] = .sent
            sent.insert(Message(process: process, vote: Vote.yes))
        case .sendNo:
            try #when(phase == .no)
            phases[process] = .sent
            sent.insert(Message(process: process, vote: Vote.no))
        case .abort:
            // A NO vote is read from the old inbox. The YES test below uses the new inbox.
            try #when(phase == .sent && (suspected || processes.contains { sender in
                previouslyReceived.contains(Message(process: sender, vote: Vote.no))
            }))
            phases[process] = .abort
        case .commit:
            try #when(phase == .sent && !suspected && processes.allSatisfy { sender in
                received.contains(Message(process: sender, vote: Vote.yes))
            })
            phases[process] = .commit
        case .idle:
            break
        }
        inboxes[process] = received
        suspectsFailure[process] = suspected
    }

    @Fairness var progress: FairnessRule<Action> { .weak(.next, on: phases, preserving: crashed) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        sent.isSubset(of: messages)
            && Set(phases.keys) == Set(processes) && Set(inboxes.keys) == Set(processes) && Set(suspectsFailure.keys) == Set(processes)
            && processes.allSatisfy { process in inboxes[process].isSubset(of: messages) }
    }
}

package enum RaynalAtomicCommitChecks {
    package typealias Run = RaynalAtomicCommitModel.Machine.ValidationScenario

    package static let upstream: Run = .run("Upstream", configuration: .init(processCount: 2), checking: [.TypeOK])
    package static let oneProcess: Run = .run("OneProcess", configuration: .init(processCount: 1), checking: [.TypeOK])
}
