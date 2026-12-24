import SwiftTLA
import SwiftTLADeclarations

/// The first-hit freeze rule, shared by `GlobalFreezePolicy`, the composed Checker's `Explore` and today's search.
/// `firstHits[field]` is the level where the field first held the goal, or zero; `level` is the successor's level.
@TLALibrary
package enum FreezeRules {
    /// The field first held the goal before this level, so it must not change.
    package static func frozenBefore(hit: Int, level: Int) -> Bool {
        hit != 0 && hit < level
    }

    package static func needsGoalObservation(hit: Int) -> Bool { hit == 0 }

    /// No field frozen before `level` changes.
    package static func permits(firstHits: [Int], changed: [Bool], level: Int) -> Bool {
        (0..<firstHits.count).allSatisfy { field in
            !Self.frozenBefore(hit: firstHits[field], level: level) || !changed[field]
        }
    }

    /// Each field without a hit that holds the goal now records `level`.
    package static func recordedHits(firstHits: [Int], containsGoal: [Bool], level: Int) -> [Int] {
        (0..<firstHits.count).map { field in
            Self.needsGoalObservation(hit: firstHits[field]) && containsGoal[field] ? level : firstHits[field]
        }
    }
}
