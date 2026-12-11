import ProbeKit
import SharedFormal

/// The macro cannot see `Tally`. It guesses `([Int]) -> Int` from the comparison with `state.limit`,
/// and emits `static let _signature_Tally_total: ([Int]) -> Int = Tally.total` for Swift to check.
@SignatureOnlyModel
enum GuessingWarehouse {
    struct State {
        var items: [Int]
        var limit: Int
    }

    static func invariant(_ state: State) -> Bool { Tally.total(state.items) <= state.limit }
}

print("guessed:", GuessingWarehouse.guessedSignature)
print("holds:", GuessingWarehouse.checkedInvariant(.init(items: [1, 2], limit: 3)))
