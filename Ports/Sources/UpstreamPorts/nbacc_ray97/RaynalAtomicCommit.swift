// A process receives messages and a fresh failure-detector reading in the same atomic step.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/nbacc_ray97/nbacc_ray97.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("nbacc_ray97") @TLAModel
package struct RaynalAtomicCommitModel {
    package typealias Message = Pair<Int, String>

    package enum Phase: String, CaseIterable, Sendable {
        case yes = "YES", no = "NO", sent = "SENT", commit = "COMMIT", abort = "ABORT", crash = "CRASH"
    }

    enum Move: CaseIterable {
        case crash, sendYes, sendNo, abort, commit, idle
    }

    @TLAName("N") package let processCount: Int

    @TLAName("pc") private(set) package var phases: [Int: Phase]
    private(set) package var sent: Set<Message> = []
    @TLAName("rcvd") private(set) package var inboxes: [Int: Set<Message>]
    @TLAName("fd") private(set) package var suspectsFailure: [Int: Bool]

    init(processCount: Int) {
        self.processCount = processCount
        phases = #anyOf(Dictionary.all(from: 1...processCount, to: [Phase.yes, Phase.no]))
        inboxes = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, Set<Message>()) })
        suspectsFailure = #anyOf(Dictionary.all(from: 1...processCount, to: [true, false]))
    }

    var processes: ClosedRange<Int> { 1...processCount }
    var crashed: Set<Int> { Set(processes.filter { phases[$0]! == Phase.crash }) }
    var messages: Set<Message> {
        Set(processes.flatMap { process in [Pair(first: process, second: "YES"), Pair(first: process, second: "NO")] })
    }

    @Assumption var validProcessCount: Bool { processCount >= 0 }

    @TLAName("Step") @Action mutating func advance(@In(\Self.processes) process: Int) throws {
        let phase = phases[process]!
        let previouslyReceived = inboxes[process]!
        let suspected = try #oneOf([true, false])
        let incoming = try #oneOf(Set.all(subsetsOf: sent))
        let received = previouslyReceived.union(incoming)
        let move = try #oneOf(Move.allCases)
        switch move {
        case .crash:
            try #when(phase != Phase.crash)
            phases[process] = Phase.crash
        case .sendYes:
            try #when(phase == Phase.yes)
            phases[process] = Phase.sent
            sent.insert(Pair(first: process, second: "YES"))
        case .sendNo:
            try #when(phase == Phase.no)
            phases[process] = Phase.sent
            sent.insert(Pair(first: process, second: "NO"))
        case .abort:
            // A NO vote is read from the old inbox. The YES test below uses the new inbox.
            try #when(phase == Phase.sent && (suspected || processes.contains { sender in
                previouslyReceived.contains(Pair(first: sender, second: "NO"))
            }))
            phases[process] = Phase.abort
        case .commit:
            try #when(phase == Phase.sent && !suspected && processes.allSatisfy { sender in
                received.contains(Pair(first: sender, second: "YES"))
            })
            phases[process] = Phase.commit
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
            && processes.allSatisfy { process in
                Phase.allCases.contains(phases[process]!)
                    && inboxes[process]!.isSubset(of: messages)
                    && Set([true, false]).contains(suspectsFailure[process]!)
            }
    }
}

package enum RaynalAtomicCommitChecks {
    package typealias Run = RaynalAtomicCommitModel.Machine.ValidationScenario

    package static let upstream: Run = .run("Upstream", configuration: .init(processCount: 2), checking: [.TypeOK])
    package static let oneProcess: Run = .run("OneProcess", configuration: .init(processCount: 1), checking: [.TypeOK])
}
