// Boyer–Moore majority voting scans a sequence while updating a candidate and a count.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Majority/Majority.tla

import SwiftTLA
import SwiftTLAMacros

/// Boyer–Moore majority voting, with the upstream MCMajority configuration.
@TLAModel
package enum MajorityModel {
    package enum Element: String, CaseIterable, FiniteTLAValueDomain {
        case A, B, C
        package static var defaultValue: Self { .A }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package enum Step: String, CaseIterable { case next = "Next" }

    package static var spec: TLASpec {
        #spec("Majority") { scope in
            Extends(.integers, .sequences, .finiteSets)
            let choices = scope.parameter(tlaName: "Value", as: Set<Element>.self,
                in: Set<Set<Element>>([Set<Element>([Element.A, Element.B, Element.C])]))
            let bound = scope.parameter(as: Int.self, in: 0...5)
            Assume(choices.count > 0 && bound >= 0)
            let votes = scope.sharedVar(tlaName: "seq", initiallyIn: Sequences(of: choices, lengths: IntRange(0, through: bound)))
            let nextVote = scope.sharedVar(tlaName: "i", initial: 1)
            let candidate = scope.sharedVar(tlaName: "cand", initiallyIn: choices)
            let balance = scope.sharedVar(tlaName: "cnt", initial: 0)

            Do(Step.next, when: nextVote <= votes.count) {
                If(balance == 0) {
                    candidate.set(votes[nextVote])
                    balance.set(1)
                }.ElseIf(candidate == votes[nextVote]) { balance += 1 }
                else: { balance.set(balance - 1) }
                nextVote += 1
            }
            WeakFairnessNext()

            Invariant("TypeOK") {
                votes.count <= bound && nextVote >= 1 && nextVote <= votes.count + 1 && balance >= 0
                    && choices.contains(candidate)
                    && votes.allSatisfy { vote in choices.contains(vote) }
            }
            Invariant("Correct") {
                nextVote <= votes.count || choices.allSatisfy { value in
                    2 * votes.count(where: { $0 == value }) <= votes.count || value == candidate
                }
            }
            let countedVotes = votes.prefix(length: nextVote - 1)
            let candidateOccurrences = countedVotes.count(where: { $0 == candidate })
            Invariant("Inv") {
                balance <= candidateOccurrences
                    && 2 * (candidateOccurrences - balance) <= nextVote - 1 - balance
                    && choices.allSatisfy { value in
                        value == candidate || 2 * countedVotes.count(where: { $0 == value }) <= nextVote - 1 - balance
                    }
            }
        }
    }
}

package enum MajorityChecks {
    package typealias Run = MajorityModel.Machine.ValidationScenario

    package static var mcMajority: Run {
        get throws {
            try .run("MCMajority",
                     configuration: .init(choices: [.A, .B, .C], bound: 5),
                     checking: [.TypeOK, .Correct, .Inv],
                     deadlock: nil)
        }
    }

    package static var scenarios: [Run] { get throws { try [mcMajority] } }
}
