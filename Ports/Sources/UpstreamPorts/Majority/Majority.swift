// Boyer–Moore majority voting scans a sequence while updating a candidate and a count.
// https://github.com/tlaplus/Examples/blob/e49bb98b42b19f73a9b9f449e6b6563a44156406/specifications/Majority/Majority.tla

import SwiftTLA
import SwiftTLAMacros

/// Boyer–Moore majority voting, with the upstream MCMajority configuration.
@Fair
@TLAName("Majority") @TLAModel
package struct MajorityModel {
    package enum Element: CaseIterable {
        case A, B, C
    }

    @TLAName("Value") package let choices: Set<Element>
    @TLAName("bound") package let maximumLength: Int

    @TLAName("seq") private(set) package var votes: [Element]
    @TLAName("i") private(set) package var nextVote = 1
    @TLAName("cand") private(set) package var candidate: Element
    @TLAName("cnt") private(set) package var balance = 0

    init(choices: Set<Element>, maximumLength: Int) {
        self.choices = choices
        self.maximumLength = maximumLength
        votes = #anyOf(Array.all(of: choices, counts: 0...maximumLength))
        candidate = #anyOf(choices)
    }

    @Assumption var validInputs: Bool { !choices.isEmpty && maximumLength >= 0 }

    @TLAName("Next") @Action mutating func next() throws {
        try #when(nextVote <= votes.count)
        let vote = votes[nextVote - 1]
        if balance == 0 {
            candidate = vote
            balance = 1
        } else if candidate == vote {
            balance += 1
        } else {
            balance = balance - 1
        }
        nextVote += 1
    }

    @TLAName("TypeOK") @Invariant var typeOK: Bool {
        votes.count <= maximumLength && nextVote >= 1 && nextVote <= votes.count + 1 && balance >= 0
            && choices.contains(candidate) && votes.allSatisfy { vote in choices.contains(vote) }
    }

    @TLAName("Correct") @Invariant var correct: Bool {
        nextVote <= votes.count || choices.allSatisfy { value in
            2 * votes.filter { $0 == value }.count <= votes.count || value == candidate
        }
    }

    @TLAName("Inv") @Invariant var inductiveInvariant: Bool {
        let positions = 0..<(nextVote - 1)
        let candidateOccurrences = positions.filter { votes[$0] == candidate }.count
        return balance <= candidateOccurrences
            && 2 * (candidateOccurrences - balance) <= nextVote - 1 - balance
            && choices.allSatisfy { value in
                value == candidate || 2 * positions.filter { votes[$0] == value }.count <= nextVote - 1 - balance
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
