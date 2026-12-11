import ProbeKit
import SharedFormal

/// Both sides are calls the macro cannot see, so nothing pins either result type: the macro must stop.
@SignatureOnlyModel
enum Unpinned {
    struct State {
        var items: [Int]
        var other: [Int]
    }

    static func invariant(_ state: State) -> Bool { Tally.total(state.items) == Tally.total(state.other) }
}
