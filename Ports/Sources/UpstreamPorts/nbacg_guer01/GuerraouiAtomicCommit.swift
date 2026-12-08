// Processes vote on a transaction while an unreliable failure detector can suspect a crash.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/nbacg_guer01/nbacg_guer01.tla

import SwiftTLA
import SwiftTLAMacros

@TLAModel
package enum GuerraouiAtomicCommitModel {
    package struct Configuration {
        @TLAName("N") package let processCount: Int
    }

    package struct State {
        @TLAName("nSntYes") package var yesVotesSent: Int = 0
        @TLAName("nSntNo") package var noVotesSent: Int = 0
        @TLAName("nSntYesF") package var faultyYesVotes: Int = 0
        @TLAName("nSntNoF") package var faultyNoVotes: Int = 0
        @TLAName("nRcvdYes") package var yesVotesReceived: [Int: Int]
        @TLAName("nRcvdNo") package var noVotesReceived: [Int: Int]
        @TLAName("pc") package var phases: [Int: FormalString]
        @TLAName("someFail") package var suspectsFailure: [Int: Bool]
    }

    package enum Action: String, CaseIterable, Sendable {
        case advanceOneProcess = "Next"
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "nbacg_guer01") { (scope: SpecificationScope, config: Configuration.Fields) in
            let processes = IntRange(1, through: config.processCount)
            let zero = Dictionary<Int, Int>.mapping(over: processes) { _ in 0 }
            let votes = Set<FormalString>(["YES", "NO"])
            let state = State.initially(in: scope,
                yesVotesReceived: .value(zero),
                noVotesReceived: .value(zero),
                phases: .oneOf(Functions(from: processes, to: votes)),
                suspectsFailure: .oneOf(Functions(from: processes, to: Bool.all)))

            Do(Action.advanceOneProcess) {
                With(processes) { process in
                    let phase = state.phases[process]
                    Either {
                        When(phase != "BYZ") {
                            state.faultyYesVotes.set(If(phase == "YES", then: state.faultyYesVotes + 1, else: state.faultyYesVotes))
                            state.faultyNoVotes.set(If(phase == "NO", then: state.faultyNoVotes + 1, else: state.faultyNoVotes))
                            state.phases[process].set("BYZ")
                        }
                        When(phase == "SENT" && state.yesVotesReceived[process] < state.yesVotesSent + state.faultyYesVotes) {
                            state.yesVotesReceived[process] += 1
                        }
                        When(phase == "SENT" && state.noVotesReceived[process] < state.noVotesSent + state.faultyNoVotes) {
                            state.noVotesReceived[process] += 1
                        }
                        When(phase == "YES" && !state.suspectsFailure[process]) {
                            state.yesVotesSent += 1
                            state.phases[process].set("SENT")
                        }
                        When(phase == "NO" && !state.suspectsFailure[process]) {
                            state.noVotesSent += 1
                            state.phases[process].set("SENT")
                        }
                        When(votes.contains(phase) && state.suspectsFailure[process]) { state.phases[process].set("ABORT") }
                        When(phase == "SENT" && state.noVotesReceived[process] > 0) { state.phases[process].set("ABORT") }
                        When(phase == "SENT" && state.noVotesReceived[process] == 0 && state.yesVotesReceived[process] >= config.processCount) {
                            state.phases[process].set("COMMIT")
                        }
                        When(true) { Skip() }
                    }
                }
            }

            // Exactly the Crash branch adds a process to this set.
            let crashed = processes.filter { process in state.phases[process] == "BYZ" }
            WeakFairnessNext(preserving: crashed)
            let counts = IntRange(0, through: config.processCount)
            let phases = Set<FormalString>(["YES", "NO", "SENT", "ABORT", "COMMIT", "BYZ"])
            Invariant("TypeOK") {
                counts.contains(state.yesVotesSent) && counts.contains(state.noVotesSent) && counts.contains(state.faultyYesVotes) && counts.contains(state.faultyNoVotes)
                Functions(from: processes, to: IntRange(0, through: state.yesVotesSent + state.faultyYesVotes)).contains(state.yesVotesReceived)
                Functions(from: processes, to: IntRange(0, through: state.noVotesSent + state.faultyNoVotes)).contains(state.noVotesReceived)
                Functions(from: processes, to: phases).contains(state.phases)
                Functions(from: processes, to: Bool.all).contains(state.suspectsFailure)
            }
            let committed = processes.contains { p in state.phases[p] == "COMMIT" }
            let aborted = processes.contains { p in state.phases[p] == "ABORT" }
            Always("AgrrLtl", !(committed && aborted))
            Temporal("AbortValidityLtl", .conditional(processes.contains { p in state.phases[p] == "NO" }, then: .always(!committed), else: .always(true)))
            Temporal("CommitValidityLtl", .conditional(processes.allSatisfy { p in state.phases[p] == "YES" && !state.suspectsFailure[p] },
                then: .always(!aborted), else: .always(true)))
            // ([] healthy) => (<> decided) is equivalent to <> (!healthy || decided).
            Temporal("TerminationLtl", .eventually(processes.contains { p in state.phases[p] == "BYZ" || state.suspectsFailure[p] }
                || processes.allSatisfy { p in state.phases[p] == "COMMIT" || state.phases[p] == "ABORT" }))
        }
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
