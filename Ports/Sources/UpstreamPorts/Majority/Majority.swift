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
    package struct State {
        @TLAName("seq") package var votes: [Element]
        @TLAName("i") package var nextVote: Int = 1
        @TLAName("cand") package var candidate: Element
        @TLAName("cnt") package var balance: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable { case next = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "Majority") { (scope: SpecificationScope) in
            Extends(.integers, .sequences, .finiteSets)
            let choices = scope.parameter(tlaName: "Value", as: Set<Element>.self,
                in: Set<Set<Element>>([Set<Element>([Element.A, Element.B, Element.C])]))
            let bound = scope.parameter(as: Int.self, in: 0...5)
            Assume(choices.count > 0 && bound >= 0)
            let state = State.initially(in: scope,
                votes: .oneOf(Sequences(of: choices, lengths: IntRange(0, through: bound))),
                candidate: .oneOf(choices))

            Do(Action.next, when: state.nextVote <= state.votes.count) {
                If(state.balance == 0) {
                    state.candidate.set(state.votes[state.nextVote])
                    state.balance.set(1)
                }.ElseIf(state.candidate == state.votes[state.nextVote]) { state.balance += 1 }
                else: { state.balance.set(state.balance - 1) }
                state.nextVote += 1
            }
            WeakFairnessNext()

            Invariant("TypeOK") {
                state.votes.count <= bound && state.nextVote >= 1 && state.nextVote <= state.votes.count + 1 && state.balance >= 0
                    && choices.contains(state.candidate)
                    && state.votes.allSatisfy { vote in choices.contains(vote) }
            }
            Invariant("Correct") {
                state.nextVote <= state.votes.count || choices.allSatisfy { value in
                    2 * state.votes.count(where: { $0 == value }) <= state.votes.count || value == state.candidate
                }
            }
            let countedVotes = state.votes.prefix(length: state.nextVote - 1)
            let candidateOccurrences = countedVotes.count(where: { $0 == state.candidate })
            Invariant("Inv") {
                state.balance <= candidateOccurrences
                    && 2 * (candidateOccurrences - state.balance) <= state.nextVote - 1 - state.balance
                    && choices.allSatisfy { value in
                        value == state.candidate || 2 * countedVotes.count(where: { $0 == value }) <= state.nextVote - 1 - state.balance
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
}
