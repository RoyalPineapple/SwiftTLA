import CompilerFixtures
import SwiftTLA
import SwiftTLAMacros

@TLAModel(.fixture)
enum IncompatibleCheckedRecordView {

    struct Record: Hashable, Sendable { let count: Int }

    @_FixtureState struct State {
        var count: Int = 1
    }

    enum Action: String, CaseIterable, Sendable {
        case inspect
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "IncompatibleCheckedRecordView") { state in
            Algorithm("model", label: "IncompatibleCheckedRecordView") {
                Do(Action.inspect, when: state.count.expr.assuming(Record.self).count == 0) {}
            }
        }
    }
}

@TLAModel(.fixture)
enum FiniteCheckedRecordView {

    enum Level: Int, CaseIterable, FiniteTLAValueDomain {
        case one = 1
        static var defaultValue: Self { .one }
        static let finiteValues = allCases
    }
    struct Record: Hashable, Sendable { let count: Int }

    @_FixtureState struct State {
        var level: Level
    }

    enum Action: String, CaseIterable, Sendable {
        case inspect
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "FiniteCheckedRecordView") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                level: .value(Level.one))
            Algorithm("model", label: "FiniteCheckedRecordView") {
                Do(Action.inspect, when: state.level.expr.assuming(Record.self).count == 0) {}
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedCheckedRecordView {

    struct Source: Hashable, Sendable { let nested: Int }
    struct Expected: Hashable, Sendable { let nested: [Int] }

    @_FixtureState struct State {
        var record: Source
    }

    enum Action: String, CaseIterable, Sendable {
        case inspect
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedCheckedRecordView") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                record: .value(Source(nested: 1)))
            Algorithm("model", label: "NestedCheckedRecordView") {
                Do(Action.inspect, when: state.record.expr.assuming(Expected.self).nested.count == 0) {}
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedCheckedSequenceView {
    @_FixtureState struct State {
        var numbers: [Int] = [1]
    }

    enum Action: String, CaseIterable, Sendable {
        case inspect
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedCheckedSequenceView") { state in
            Algorithm("model", label: "NestedCheckedSequenceView") {
                Do(Action.inspect, when: state.numbers.expr.assuming(Array<Array<Int>>.self) == [[1]]) {}
            }
        }
    }
}

@TLAModel(.fixture)
enum NestedCheckedSetView {
    @_FixtureState struct State {
        var members: Set<Int>
    }

    enum Action: String, CaseIterable, Sendable {
        case inspect
        case Terminating
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "NestedCheckedSetView") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                members: .value(Set<Int>([1])))
            Algorithm("model", label: "NestedCheckedSetView") {
                Do(Action.inspect, when: state.members.expr.assuming(SetExpr<[Int]>.self).isEmpty) {}
            }
        }
    }
}

@TLAModel(.fixture)
enum CheckedTupleSequence {

    typealias Item = OneOf<Int, Bool>
    typealias Items = [Item]

    @_FixtureState struct State {
        var number: Int = 3
        var items: [OneOf<Int, Bool>]
        var integers: [Int] = [Int]()
    }

    enum Action: String, CaseIterable, Sendable {
        case copy
        case copyIntegers
    }

    static var spec: TLASpec {
        #spec(State.self, actions: Action.self, named: "CheckedTupleSequence") { (initialScope: SpecificationScope) in
            let state = State.initially(in: initialScope,
                items: .value([Item]()))

            let pair = Pair<Int, Bool>.literal(state.number, true)
            Do(Action.copy) { state.items.set(pair.assuming(Items.self)) }
            Do(Action.copyIntegers) { state.integers.set(pair.assuming(Array<Int>.self)) }
        }
    }
}
