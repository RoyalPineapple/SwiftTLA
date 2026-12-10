import SwiftTLA
import SwiftTLAMacros

/// One step whose five arms produce two pairs of equal successors: equal records in a union,
/// and equal dictionaries built in different insertion orders.
@TLAModel
package enum DuplicateUnionSuccessorModel {
    package enum Tag: String, CaseIterable, FiniteTLAValueDomain, FormalCollectionElement {
        case none = "None"
        package static var defaultValue: Self { .none }
        package static let finiteValues = allCases
        package var tlaValue: TLAValue { .constant(rawValue) }
    }
    package struct Mark: Hashable, Sendable, FormalCollectionElement {
        package let label: FormalString
        package let weight: Int
    }
    package typealias Slot = OneOf<Mark, Tag>

    package struct State {
        package var slot: Slot = Slot.second(Tag.none)
        package var marks: FormalDictionary<Int, Slot> = [:]
    }

    package enum Action: String, CaseIterable, Sendable {
        case pick
    }

    package static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.pick) {
                Either {
                    When(true) {
                        Assign(state.slot, to: Slot.first(Mark(label: "a", weight: 1)))
                        Assign(state.marks, to: [1: Slot.first(Mark(label: "a", weight: 1)), 2: Slot.first(Mark(label: "b", weight: 2))])
                    }
                    When(true) { Assign(state.slot, to: Slot.first(Mark(label: "b", weight: 2))) }
                    When(true) {
                        Assign(state.slot, to: Slot.first(Mark(label: "a", weight: 1)))
                        Assign(state.marks, to: [2: Slot.first(Mark(label: "b", weight: 2)), 1: Slot.first(Mark(label: "a", weight: 1))])
                    }
                    When(true) { Assign(state.slot, to: Slot.second(Tag.none)) }
                    When(true) { Assign(state.slot, to: Slot.first(Mark(label: "b", weight: 2))) }
                }
            }
        }
    }
}
