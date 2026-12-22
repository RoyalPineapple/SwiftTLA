import SwiftTLA
import SwiftTLAMacros

/// Each invariant reads the `Entry` payload of `slot` through a checked view, which fails when `slot` holds an `Int`.
@TLAModel
struct CheckedViewInvariantMachine {
    struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
    typealias Slot = OneOf<Int, Entry>

    private(set) var slot: Slot = OneOf<Int, Entry>.second(Entry(id: 1, limit: 2))

    @Action mutating func replace() {
        slot = OneOf<Int, Entry>.first(0)
    }

    @Action mutating func zero() {
        slot = OneOf<Int, Entry>.second(Entry(id: 0, limit: 2))
    }

    @TLAName("WithinLimit") @Invariant var withinLimit: Bool {
        slot.secondValue!.id == 1 && slot.secondValue!.limit == 2
    }

    @TLAName("ShortCircuit") @Invariant var shortCircuit: Bool {
        slot == OneOf<Int, Entry>.first(0) || slot.secondValue!.limit == 2
    }

    @TLAName("SkippedView") @Invariant var skippedView: Bool {
        true || slot.secondValue!.id == 1
    }

    @TLAName("RequiredView") @Invariant var requiredView: Bool {
        (true || slot.secondValue!.id == 1) && slot.secondValue!.limit == 2
    }

    @TLAName("EarlierFailure") @Invariant var earlierFailure: Bool {
        5 / slot.secondValue!.id == 5 && slot.secondValue!.limit == 2
    }
}
