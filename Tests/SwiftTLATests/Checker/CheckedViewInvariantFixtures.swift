import SwiftTLA
import SwiftTLAMacros

/// Each invariant reads the `Entry` payload of `slot` through a checked view, which fails when `slot` holds the sentinel.
@TLAModel
struct CheckedViewInvariantMachine {
    struct Missing: Hashable, Sendable { let code: Int }
    struct Entry: Hashable, Sendable { let id: Int; let limit: Int }
    typealias Slot = OneOf<Missing, Entry>

    private(set) var slot: Slot = OneOf<Missing, Entry>.second(Entry(id: 1, limit: 2))

    @Action mutating func replace() {
        slot = OneOf<Missing, Entry>.first(Missing(code: 0))
    }

    @Action mutating func zero() {
        slot = OneOf<Missing, Entry>.second(Entry(id: 0, limit: 2))
    }

    @TLAName("WithinLimit") @Invariant var withinLimit: Bool {
        slot.secondValue!.id == 1 && slot.secondValue!.limit == 2
    }

    @TLAName("ShortCircuit") @Invariant var shortCircuit: Bool {
        slot == OneOf<Missing, Entry>.first(Missing(code: 0)) || slot.secondValue!.limit == 2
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
