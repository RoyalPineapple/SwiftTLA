import ProbeKit
import SharedFormal

/// `Tally.mean` returns Double. The macro, blind to it, guesses `-> Int` from `state.limit`.
/// Swift rejects the generated assertion: the guess is checked, but the macro had no way to know.
@SignatureOnlyModel
enum WrongGuess {
    struct State {
        var items: [Int]
        var limit: Int
    }

    static func invariant(_ state: State) -> Bool { Tally.mean(state.items) <= state.limit }
}

print(WrongGuess.guessedSignature)
