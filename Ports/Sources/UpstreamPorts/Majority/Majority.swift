// Boyer–Moore majority voting scans a sequence while updating a candidate and a count.
// https://github.com/tlaplus/Examples/blob/ceeaa904140e3e03781cb2a79cd6c6d8b8b08e10/specifications/Majority/Majority.tla

import SwiftTLA
import SwiftTLAMacros

/// Boyer–Moore majority voting, with the upstream MCMajority configuration.
@TLAModel
package enum MajorityModel {
    package enum Element: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case A, B, C
        package static var defaultValue: Self { .A }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Configuration {
        @TLAName("Value") package let choices: FormalSet<Element>
        @TLAName("bound") package let maximumLength: Int
    }

    package struct State {
        @TLAName("seq") package var votes: [Element]
        @TLAName("i") package var nextVote: Int = 1
        @TLAName("cand") package var candidate: Element
        @TLAName("cnt") package var balance: Int = 0
    }

    package enum Action: String, CaseIterable, Sendable { case next = "Next" }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self, configuration: Configuration.self, named: "Majority") { (scope: SpecificationScope, config: Configuration.Fields) in
            Extends(.integers, .sequences, .finiteSets)
            Assume(config.choices.count > 0 && config.maximumLength >= 0)
            let state = State.initially(in: scope,
                votes: .oneOf(Sequences(of: config.choices, lengths: IntRange(0, through: config.maximumLength))),
                candidate: .oneOf(config.choices))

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
                state.votes.count <= config.maximumLength && state.nextVote >= 1 && state.nextVote <= state.votes.count + 1 && state.balance >= 0
                    && config.choices.contains(state.candidate)
                    && state.votes.allSatisfy { vote in config.choices.contains(vote) }
            }
            Invariant("Correct") {
                state.nextVote <= state.votes.count || config.choices.allSatisfy { value in
                    2 * state.votes.count(where: { $0 == value }) <= state.votes.count || value == state.candidate
                }
            }
            let countedVotes = state.votes.prefix(length: state.nextVote - 1)
            let candidateOccurrences = countedVotes.count(where: { $0 == state.candidate })
            Invariant("Inv") {
                state.balance <= candidateOccurrences
                    && 2 * (candidateOccurrences - state.balance) <= state.nextVote - 1 - state.balance
                    && config.choices.allSatisfy { value in
                        value == state.candidate || 2 * countedVotes.count(where: { $0 == value }) <= state.nextVote - 1 - state.balance
                    }
            }
        }
    }
}

package enum MajorityChecks {
    package typealias Run = MajorityModel.Machine.ValidationScenario

    package static let mcMajority = run("MCMajority", maximumLength: 5)
    package static let shortBallots = run("ShortBallots", maximumLength: 2)
    package static let scenarios = [mcMajority, shortBallots]

    private static func run(_ name: String, maximumLength: Int) -> Run {
        .run(name, configuration: .init(choices: [.A, .B, .C], maximumLength: maximumLength),
             checking: [.TypeOK, .Correct, .Inv], deadlock: nil)
    }
}
