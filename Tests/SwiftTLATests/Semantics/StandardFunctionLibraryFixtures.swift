import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel
struct PointwiseFunctionModel {
    var left: [Int: Int] = [1: 10, 3: 30]
    var right: [Int: Int] = [1: 2, 3: 4, 8: 8]
    var result: [Int: Int] = [:]
    var image: Set<Int> = Set<Int>([])

    @Action("combine") mutating func combine() {
        result = FunctionOperators.pointwise(left, right) { left, right in left - right }
    }

    @Action("missing") mutating func missing() {
        result = FunctionOperators.pointwise(right, left) { left, right in left - right }
    }

    @Action("range") mutating func range() { image = FunctionOperators.range(result) }
    @Action("restrict") mutating func restrict() { result = FunctionOperators.restrict(left, Set([3])) }
}

@TLAModel(.fixture)
enum StandardUtilityModel {
    @_FixtureState struct State {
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
struct LinkedLexicographicOrderModel {
    var left: ZeroBasedSequence<Int> = [0: 1, 1: 2]
    var right: ZeroBasedSequence<Int> = [0: 1, 1: 3, 2: 0]
    var ordered: Bool = false

    @Action("compare") mutating func compare() {
        ordered = ZeroBasedSequenceOperators.lexicographicallyPrecedesOrEquals(left, right)
    }

    @Action("exchange") mutating func exchange() {
        left = [0: 1, 1: 3, 2: 0]
        right = [0: 1, 1: 2]
    }

    @Action("properPrefix") mutating func properPrefix() {
        left = [0: 1]
        right = [0: 1, 1: 2]
    }

    @Action("empty") mutating func empty() { left = [:] }

    @Action("equal") mutating func equal() {
        left = [0: 1, 1: 2]
        right = [0: 1, 1: 2]
    }
}
