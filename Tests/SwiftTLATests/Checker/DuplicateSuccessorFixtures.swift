import SwiftTLA
import SwiftTLAMacros

/// One step whose five arms produce two pairs of equal successors: equal records in a union,
/// and equal dictionaries built in different insertion orders.
@TLAModel
package struct DuplicateUnionSuccessorModel {
    package enum Tag: CaseIterable {
        @TLAName("None") case none
    }
    package struct Mark: Hashable, Sendable, FormalCollectionElement {
        package let label: String
        package let weight: Int
    }
    package typealias Slot = OneOf<Mark, Tag>

    private(set) package var slot: Slot = OneOf<Mark, Tag>.second(Tag.none)
    private(set) package var marks: FormalDictionary<Int, Slot> = [:]

    // A choice over a range runs its values in order, so the arms run first to fifth.
    @Action("pick") mutating func pick() throws {
        let arm = try oneOf(1...5)
        if arm == 1 {
            slot = OneOf<Mark, Tag>.first(Mark(label: "a", weight: 1))
            marks = [1: OneOf<Mark, Tag>.first(Mark(label: "a", weight: 1)), 2: OneOf<Mark, Tag>.first(Mark(label: "b", weight: 2))]
        } else if arm == 2 {
            slot = OneOf<Mark, Tag>.first(Mark(label: "b", weight: 2))
        } else if arm == 3 {
            slot = OneOf<Mark, Tag>.first(Mark(label: "a", weight: 1))
            marks = [2: OneOf<Mark, Tag>.first(Mark(label: "b", weight: 2)), 1: OneOf<Mark, Tag>.first(Mark(label: "a", weight: 1))]
        } else if arm == 4 {
            slot = OneOf<Mark, Tag>.second(Tag.none)
        } else {
            slot = OneOf<Mark, Tag>.first(Mark(label: "b", weight: 2))
        }
    }
}
