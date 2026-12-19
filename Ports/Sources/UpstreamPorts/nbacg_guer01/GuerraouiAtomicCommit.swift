// Processes vote on a transaction while an unreliable failure detector can suspect a crash.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/nbacg_guer01/nbacg_guer01.tla

import SwiftTLA
import SwiftTLAMacros

@TLAName("nbacg_guer01") @TLAModel
package struct GuerraouiAtomicCommitModel {
    package enum Phase: String, CaseIterable, Sendable {
        case yes = "YES", no = "NO", sent = "SENT", abort = "ABORT", commit = "COMMIT", byz = "BYZ"
    }

    enum Move: CaseIterable {
        case crash, receiveYes, receiveNo, sendYes, sendNo, suspectFailure, abortOnNo, commit, stutter
    }

    @TLAName("N") package let processCount: Int

    @TLAName("nSntYes") private(set) package var yesVotesSent = 0
    @TLAName("nSntNo") private(set) package var noVotesSent = 0
    @TLAName("nSntYesF") private(set) package var faultyYesVotes = 0
    @TLAName("nSntNoF") private(set) package var faultyNoVotes = 0
    @TLAName("nRcvdYes") private(set) package var yesVotesReceived: [Int: Int]
    @TLAName("nRcvdNo") private(set) package var noVotesReceived: [Int: Int]
    @TLAName("pc") private(set) package var phases: [Int: Phase]
    @TLAName("someFail") private(set) package var suspectsFailure: [Int: Bool]

    var processes: ClosedRange<Int> { 1...processCount }
    var crashed: Set<Int> { Set(processes.filter { process in phases[process]! == .byz }) }
    var committed: Bool { processes.contains { process in phases[process]! == .commit } }
    var aborted: Bool { processes.contains { process in phases[process]! == .abort } }

    init(processCount: Int) {
        self.processCount = processCount
        yesVotesReceived = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, 0) })
        noVotesReceived = Dictionary(uniqueKeysWithValues: (1...processCount).map { process in (process, 0) })
        phases = #anyOf(Dictionary.all(from: 1...processCount, to: [Phase.yes, Phase.no]))
        suspectsFailure = #anyOf(Dictionary.all(from: 1...processCount, to: [false, true]))
    }

    @TLAName("Next") @Action mutating func advanceOneProcess() throws {
        let process = try #oneOf(processes)
        let phase = phases[process]!
        let move = try #oneOf(Move.allCases)
        switch move {
        case .crash:
            try #when(phase != .byz)
            faultyYesVotes = phase == .yes ? faultyYesVotes + 1 : faultyYesVotes
            faultyNoVotes = phase == .no ? faultyNoVotes + 1 : faultyNoVotes
            phases[process] = .byz
        case .receiveYes:
            try #when(phase == .sent && yesVotesReceived[process]! < yesVotesSent + faultyYesVotes)
            yesVotesReceived[process] = yesVotesReceived[process]! + 1
        case .receiveNo:
            try #when(phase == .sent && noVotesReceived[process]! < noVotesSent + faultyNoVotes)
            noVotesReceived[process] = noVotesReceived[process]! + 1
        case .sendYes:
            try #when(phase == .yes && !suspectsFailure[process]!)
            yesVotesSent += 1
            phases[process] = .sent
        case .sendNo:
            try #when(phase == .no && !suspectsFailure[process]!)
            noVotesSent += 1
            phases[process] = .sent
        case .suspectFailure:
            try #when((phase == .yes || phase == .no) && suspectsFailure[process]!)
            phases[process] = .abort
        case .abortOnNo:
            try #when(phase == .sent && noVotesReceived[process]! > 0)
            phases[process] = .abort
        case .commit:
            try #when(phase == .sent && noVotesReceived[process]! == 0 && yesVotesReceived[process]! >= processCount)
            phases[process] = .commit
        case .stutter:
            break
        }
    }

    // Exactly the crash branch adds a process to this set.
    @Fairness var progress: FairnessRule<Action> { .weak(.next, preserving: crashed) }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        let counts = 0...processCount
        return counts.contains(yesVotesSent) && counts.contains(noVotesSent)
            && counts.contains(faultyYesVotes) && counts.contains(faultyNoVotes)
            && Set(yesVotesReceived.keys) == Set(processes) && Set(noVotesReceived.keys) == Set(processes) && Set(phases.keys) == Set(processes)
            && Set(suspectsFailure.keys) == Set(processes)
            && processes.allSatisfy { process in
                (0...(yesVotesSent + faultyYesVotes)).contains(yesVotesReceived[process]!)
                    && (0...(noVotesSent + faultyNoVotes)).contains(noVotesReceived[process]!)
                    && Phase.allCases.contains(phases[process]!)
                    && Set([false, true]).contains(suspectsFailure[process]!)
            }
    }

    @TLAName("AgrrLtl") @Temporal var agreement: TemporalProperty { .always(!(committed && aborted)) }

    @TLAName("AbortValidityLtl") @Temporal var abortValidity: TemporalProperty {
        .conditional(processes.contains { process in phases[process]! == .no }, then: .always(!committed), else: .always(true))
    }

    @TLAName("CommitValidityLtl") @Temporal var commitValidity: TemporalProperty {
        .conditional(processes.allSatisfy { process in phases[process]! == .yes && !suspectsFailure[process]! },
            then: .always(!aborted), else: .always(true))
    }

    // ([] healthy) => (<> decided) is equivalent to <> (!healthy || decided).
    @TLAName("TerminationLtl") @Temporal var termination: TemporalProperty {
        .eventually(processes.contains { process in phases[process]! == .byz || suspectsFailure[process]! }
            || processes.allSatisfy { process in phases[process]! == .commit || phases[process]! == .abort })
    }
}

package enum GuerraouiAtomicCommitChecks {
    package typealias Run = GuerraouiAtomicCommitModel.Machine.ValidationScenario

    private static func check(_ name: String, processes: Int, properties: Set<GuerraouiAtomicCommitModel.Machine.Property>) -> Run {
        .run(name, configuration: .init(processCount: processes), checking: properties)
    }

    private static let temporal: Set<GuerraouiAtomicCommitModel.Machine.Property> =
        [.TypeOK, .AgrrLtl, .AbortValidityLtl, .CommitValidityLtl, .TerminationLtl]

    package static let upstream = check("Upstream", processes: 3, properties: temporal)
    package static let ap = check("AP", processes: 3, properties: [.TypeOK])
    package static let oneProcess = check("OneProcess", processes: 1, properties: temporal)
    package static let apOneProcess = check("APOneProcess", processes: 1, properties: [.TypeOK])
    package static let scenarios = [upstream, ap, oneProcess, apOneProcess]
}
