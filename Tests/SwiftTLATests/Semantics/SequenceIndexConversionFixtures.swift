import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

/// A zero-based sequence field beside a one-based array field. `rotate` and `reverse` rotate the zero-based
/// field; `one` is never written, so the tests can see that a write of `zero` leaves it alone.
@TLAModel(.fixture)
enum AuthoredSequenceStorageModel {
    typealias Offsets = ZeroBasedSequence<Int>

    @_FixtureState struct State {
        var zero: Offsets
        var one: [Int] = [3, 1, 3]
        var marked = false

        static var initial: Self {
            .init(zero: [0: 3, 1: 1, 2: 3], one: [3, 1, 3], marked: false)
        }
    }

    enum Action: String, CaseIterable, Sendable { case rotate, reverse, overflowingRotation, mark }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, initially: .init(marked: .oneOf(SetExpr<Bool>.literal(false, true)))) { state in
            Do(Action.rotate) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: 1))
            }
            Do(Action.reverse) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: -1))
            }
            Do(Action.overflowingRotation) {
                Assign(state.zero, to: ZeroBasedSequenceOperators.rotation(of: state.zero, leftBy: Int.max))
            }
            Do(Action.mark) { Assign(state.marked, to: true) }
        }
    }
}
