import SwiftTLA
import SwiftTLAMacros

@TLAModel
enum PointwiseFunctionModel {
    struct State {
        var left: [Int: Int] = [1: 10, 3: 30]
        var right: [Int: Int] = [1: 2, 3: 4, 8: 8]
        var result: [Int: Int] = [:]
        var image: Set<Int> = []
    }

    enum Action: String, CaseIterable, Sendable { case combine, missing, range, restrict }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.combine) {
                state.result.set(FunctionOperators.pointwise(state.left, state.right) { left, right in left - right })
            }
            Do(Action.missing) {
                state.result.set(FunctionOperators.pointwise(state.right, state.left) { left, right in left - right })
            }
            Do(Action.range) {
                state.image.set(FunctionOperators.range(state.result))
            }
            Do(Action.restrict) {
                state.result.set(FunctionOperators.restrict(state.left, Set([3])))
            }
        }
    }
}

@TLAModel
enum StandardUtilityModel {
    struct State {
        var items: [Int] = [1, 2, 2]
        var image: Set<Int> = []
        var last: Int = 0
        var empty: Bool = false
        var overlaps: Bool = false
    }

    enum Action: String, CaseIterable, Sendable { case inspect, clear, last }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { state in
            Do(Action.inspect) {
                state.image.set(CollectionOperators.sequenceToSet(state.items))
                state.empty.set(CollectionOperators.isEmpty(state.items))
                state.overlaps.set(CollectionOperators.intersects(state.image, Set([2])))
            }
            Do(Action.clear) {
                state.items.set([])
            }
            Do(Action.last) {
                state.last.set(CollectionOperators.last(state.items))
            }
        }
    }
}

@TLAModel
enum LinkedLexicographicOrderModel {
    struct State {
        var left: ZeroBasedSequence<Int>
        var right: ZeroBasedSequence<Int>
        var ordered: Bool = false
    }

    enum Action: String, CaseIterable, Sendable {
        case compare, exchange, properPrefix, empty, equal
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self) { (scope: SpecificationScope) in
            let state = State.initially(in: scope,
                left: .value(ZeroBasedSequence<Int>.literal(1, 2)),
                right: .value(ZeroBasedSequence<Int>.literal(1, 3, 0)))
            Do(Action.compare) {
                state.ordered.set(ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(state.left, state.right))
            }
            Do(Action.exchange) {
                state.left.set(ZeroBasedSequence<Int>.literal(1, 3, 0))
                state.right.set(ZeroBasedSequence<Int>.literal(1, 2))
            }
            Do(Action.properPrefix) {
                state.left.set(ZeroBasedSequence<Int>.literal(1))
                state.right.set(ZeroBasedSequence<Int>.literal(1, 2))
            }
            Do(Action.empty) {
                state.left.set(ZeroBasedSequence<Int>.literal())
            }
            Do(Action.equal) {
                state.left.set(ZeroBasedSequence<Int>.literal(1, 2))
                state.right.set(ZeroBasedSequence<Int>.literal(1, 2))
            }
        }
    }
}
