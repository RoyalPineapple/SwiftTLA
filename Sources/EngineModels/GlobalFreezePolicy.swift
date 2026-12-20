import SwiftTLA
import SwiftTLAMacros

/// Implements the first-hit freeze rule for an exhaustive search.
///
/// ## Why this matters
///
/// Some checks need to stop changes to a field after a particular value first appears anywhere in a breadth-first search.
/// `FreezeOnFirstHit` selects dictionary fields and a goal value for this rule. Each field has its own first-hit level.
///
/// Suppose a dictionary first contains the goal at level five. Candidates at level five can still change that dictionary.
/// Starting at level six, the dictionary must stay equal to its previous value. The recorded first-hit level remains five.
/// This restriction applies across the entire traversal, including candidate paths that do not contain the goal themselves.
///
/// ## Inputs and decisions
///
/// `FreezeTraversal` in `GlobalFreeze.swift` owns the dictionary values, the goal value and the observed first-hit levels.
/// This model receives numbers and Booleans for the selected fields. All field arrays use the same zero-based indexes.
///
/// - `firstHits[field]` holds the recorded level, and zero means that the goal has not appeared in the field.
/// - `successorLevel` is the positive level of the proposed destination state.
/// - `changed[field]` tells whether the destination field differs from the source field.
/// - `containsGoal[field]` tells whether the destination field contains the requested value.
///
/// `frozenBefore` determines whether a field's first hit predates the candidate level. Only then must the field stay equal to its source value.
/// `permits` applies that rule to every field. The adapter compares every required frozen field before it evaluates new first hits.
/// A rejected candidate cannot cause another field to freeze. If the candidate passes, `recordedHits` records the new levels of fields that first contain the goal.
///
/// The product calls these generated helpers directly. The stateful `decide` action applies them to the same observations and produces `admitted` and `result`.
///
/// ## What the invariants check
///
/// The model checks that admission is exactly the equality rule for fields with earlier hits.
/// A rejected move cannot record any new hit. An existing hit stays unchanged and an admitted move records exactly the new hits.
/// There must be one valid recorded level per field, including the zero sentinel for unknown levels. `terminates` requires that the decision completes.
/// These claims depend on the supplied level, equality and membership observations. The driver computes them from the authored machine's actual snapshots.
@Fair
@TLAModel
package struct GlobalFreezePolicy {
    package let firstHits: [Int]
    package let successorLevel: Int
    package let changed: [Bool]
    package let containsGoal: [Bool]

    private(set) package var admitted: Bool = false
    private(set) package var result: [Int] = []
    private(set) package var finished: Bool = false

    @Assumption var validObservation: Bool {
        successorLevel > 0 && firstHits.count == changed.count && firstHits.count == containsGoal.count
            && firstHits.allSatisfy { hit in hit >= 0 && hit <= successorLevel }
    }

    static func frozenBefore(hit: Int, level: Int) -> Bool {
        hit != 0 && hit < level
    }

    static func needsGoalObservation(hit: Int) -> Bool { hit == 0 }

    static func permits(firstHits: [Int], changed: [Bool], level: Int) -> Bool {
        (0..<firstHits.count).allSatisfy { field in
            !Self.frozenBefore(hit: firstHits[field], level: level) || !changed[field]
        }
    }

    static func recordedHits(firstHits: [Int], containsGoal: [Bool], level: Int) -> [Int] {
        (0..<firstHits.count).map { field in
            Self.needsGoalObservation(hit: firstHits[field]) && containsGoal[field] ? level : firstHits[field]
        }
    }

    @Action mutating func decide() throws {
        try #when(!finished)
        admitted = Self.permits(firstHits: firstHits, changed: changed, level: successorLevel)
        result = admitted ? Self.recordedHits(firstHits: firstHits, containsGoal: containsGoal, level: successorLevel) : firstHits
        finished = true
    }

    @Invariant var admissibleExactlyWhenFrozenFieldsMatch: Bool {
        !finished || admitted == (0..<firstHits.count).allSatisfy { field in
            firstHits[field] == 0 || firstHits[field] == successorLevel || !changed[field]
        }
    }

    @Invariant var eachFieldRetainsOneHitLevel: Bool {
        !finished || (result.count == firstHits.count && result.allSatisfy { hit in hit >= 0 && hit <= successorLevel })
    }

    @Invariant var rejectedMoveRecordsNoHits: Bool {
        !finished || admitted || result == firstHits
    }

    @Invariant var existingHitsNeverChange: Bool {
        !finished || (result.count == firstHits.count && (0..<firstHits.count).allSatisfy { field in
            firstHits[field] == 0 || result[field] == firstHits[field]
        })
    }

    @Invariant var admittedMoveRecordsExactlyNewHits: Bool {
        !finished || !admitted || (result.count == firstHits.count && (0..<firstHits.count).allSatisfy { field in
            firstHits[field] != 0 || result[field] == (containsGoal[field] ? successorLevel : 0)
        })
    }

    @Temporal var terminates: TemporalProperty { .eventually(finished) }
}
