import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum StandardFoldLibraryModel {
    struct State {
        var elements: Set<Int> = [1, 2, 3]
        var total: Int = 0
    }

    enum Action: String, CaseIterable, Sendable { case fold, empty, overflow }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.fold) {
                state.total.set(FoldOperators.mapThenFoldSet(
                    { mapped, rest in mapped - 2 * rest }, base: 5,
                    mapping: { item in item * item },
                    choose: { remaining in
                        Select(from: remaining) { item in remaining.allSatisfy { other in item.expr >= other.expr } }
                    }, over: state.elements))
            }
            Do(Action.empty) {
                state.total.set(FoldOperators.mapThenFoldSet(
                    { mapped, rest in mapped - 2 * rest }, base: 5,
                    mapping: { item in item * item },
                    choose: { remaining in Select(from: remaining) { _ in true } },
                    over: Set<Int>()))
            }
            Do(Action.overflow) {
                state.total.set(FoldOperators.mapThenFoldSet(
                    { mapped, rest in mapped - 2 * rest }, base: 5,
                    mapping: { item in Int.max + item },
                    choose: { remaining in
                        Select(from: remaining) { item in remaining.allSatisfy { other in item.expr >= other.expr } }
                    }, over: state.elements))
            }
        }
    }
}
