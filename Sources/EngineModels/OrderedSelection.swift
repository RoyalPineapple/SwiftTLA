import SwiftTLA
import SwiftTLAMacros

/// Finds the first member of an ordered finite collection that satisfies a predicate.
///
/// ## Why this matters
///
/// A predicate can depend on the author's machine state and can itself throw an error. The caller must evaluate candidates in their defined order.
/// If an earlier candidate matches, the search needs no later evaluations. This matters when a later candidate has an evaluation failure.
/// This search provides the first-match policy used by `NativeMachineOperations.swift`.
///
/// ## Representation
///
/// The configuration for the model check supplies `matches`, one Boolean for each candidate in input order.
/// `position` is the zero-based index of the next candidate. `selected` is the one-based index of the chosen candidate, or zero when no match exists.
/// `finished` marks the end of the scan.
///
/// The generated static `decision(position:count:matches:)` chooses `.advance`, `.selected` or `.exhausted`.
/// The runtime calls that function with the current position and the actual predicate result. The host evaluates the predicate and retains the actual member.
/// A position equal to the candidate count means the collection is exhausted. A match selects the current position. Otherwise the search advances by one.
/// `scan` applies the same function to the configured Boolean array and updates the position or final selection.
///
/// ## What the model checks
///
/// `earlierMembersDidNotMatch` requires every position before the current position to have a false predicate result.
/// `selectedIsFirstMatch` requires a successful selection to identify the current matching entry. A result of zero requires the scan to have exhausted the collection.
/// The claims establish the first satisfying entry for the supplied ordered collection. `terminates` requires the finite scan to finish.
/// The runtime stops evaluating the predicate when the generated decision selects an entry.
@Fair
@TLAModel
package struct OrderedSelection {
    package enum Decision: String, CaseIterable, Sendable {
        case advance, selected, exhausted
    }
    let matches: [Bool]
    private(set) var position = 0
    private(set) var selected = 0
    private(set) var finished = false

    static func decision(position: Int, count: Int, matches: Bool) -> Decision {
        position == count ? Decision.exhausted : (matches ? Decision.selected : Decision.advance)
    }

    @Action mutating func scan() throws {
        try #when(!finished)
        let answer = Self.decision(position: position, count: matches.count,
            matches: position < matches.count && matches[position])
        if answer == Decision.advance {
            position += 1
        } else {
            selected = answer == Decision.selected ? position + 1 : 0
            finished = true
        }
    }

    // swiftlint:disable:next identifier_name
    @Action mutating func Terminating() throws { try #when(finished) }

    @Invariant var earlierMembersDidNotMatch: Bool {
        position >= 0 && position <= matches.count && (0..<position).allSatisfy { earlier in !matches[earlier] }
    }
    @Invariant var selectedIsFirstMatch: Bool {
        !finished || (selected == 0 ? position == matches.count
            : selected == position + 1 && position >= 0 && position < matches.count && matches[position])
    }
    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
